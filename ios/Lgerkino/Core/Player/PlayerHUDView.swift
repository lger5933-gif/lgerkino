import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Ultra-minimalist, overflow-proof Obsidian + Warm Amber player HUD:
/// - Strict viewport clamping guarantees Back, Play, Settings & Fullscreen buttons are ALWAYS reachable in portrait & landscape
/// - Isolated 5Hz timeline scrubber subview eliminates main-thread HUD button lag
/// - Tactile micro-animations: orbital buffering ring with live speed, directional skip kick, heart burst & floating drag time bubble
struct PlayerHUDView: View {
    @EnvironmentObject private var container: AppContainer
    @ObservedObject var coordinator: PlayerCoordinator
    @ObservedObject var danmuEngine: DanmuEngine
    @ObservedObject var castManager: CastManager
    @ObservedObject var liveDanmuService: LiveDanmuService
    @ObservedObject var orientation = OrientationManager.shared
    @ObservedObject var proMotion = ProMotionDisplayPacer.shared
    @ObservedObject var subtitleManager = ExternalSubtitleManager.shared
    #if canImport(UIKit)
    @ObservedObject var videoEnhancer: VideoEnhancementController
    #endif

    @Binding var isHUDVisible: Bool
    @Binding var isScreenLocked: Bool
    @Binding var showTelemetryOverlay: Bool
    @Binding var isTransientControlOpen: Bool
    let onClose: () -> Void
    let onInteraction: () -> Void

    @State private var activeDrawer: PlayerDrawer?
    @State private var newBlockWord: String = ""
    @State private var skipBackSpin: Double = 0
    @State private var skipForwardSpin: Double = 0
    @State private var followHeartPop: Bool = false
    @State private var showSpeedPicker: Bool = false
    @State private var scrubPreviewTime: TimeInterval?

    private enum PlayerDrawer: String, Identifiable {
        case danmu
        case tracks
        case cast
        case settings
        case episodes
        case liveStream
        case bilibiliStream
        var id: String { rawValue }
    }

    private let speedPresets: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0]

    var body: some View {
        GeometryReader { hudGeo in
            let isLandscape = hudGeo.size.width > hudGeo.size.height
            let viewportWidth = hudGeo.size.width

            ZStack {
                // Subtle top/bottom vignette gradients when HUD is visible
                if isHUDVisible && !isScreenLocked {
                    VStack(spacing: 0) {
                        // Eased (ease-out) scrim stops: smooth falloff without the visible band of a 2-stop gradient
                        LinearGradient(
                            stops: [
                                .init(color: Color.black.opacity(0.62), location: 0.0),
                                .init(color: Color.black.opacity(0.40), location: 0.30),
                                .init(color: Color.black.opacity(0.17), location: 0.62),
                                .init(color: Color.black.opacity(0.05), location: 0.85),
                                .init(color: Color.clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: isLandscape ? 120 : 132)

                        Spacer()

                        LinearGradient(
                            stops: [
                                .init(color: Color.clear, location: 0.0),
                                .init(color: Color.black.opacity(0.06), location: 0.18),
                                .init(color: Color.black.opacity(0.22), location: 0.42),
                                .init(color: Color.black.opacity(0.50), location: 0.72),
                                .init(color: Color.black.opacity(0.78), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: isLandscape ? 190 : 210)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                // Live parameter telemetry card (top-left under top bar)
                if isHUDVisible && !isScreenLocked && (showTelemetryOverlay || isLandscape) {
                    VStack {
                        HStack {
                            telemetryFloatingCard
                                .frame(
                                    maxWidth: isLandscape ? max(230, viewportWidth * 0.24) : viewportWidth - 32,
                                    alignment: .leading
                                )
                            Spacer()
                        }
                        .padding(.top, 62)
                        .padding(.leading, isLandscape ? 20 : 16)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
                }

                // Persistent tappable pill when 2x hold speed is locked via swipe-down
                if coordinator.isHoldSpeedLocked && !isScreenLocked {
                    VStack {
                        Button {
                            coordinator.unlockHoldSpeed()
                            onInteraction()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                                Text(String(format: "%.1fx", coordinator.activeHoldSpeed))
                                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                Text("· 点击恢复")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7.5)
                            .playerChromeGlass(in: Capsule(style: .continuous))
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                        .padding(.top, isHUDVisible ? 64 : 18)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // Toast notification pill
                if let toast = coordinator.toastBanner {
                    VStack {
                        Text(toast)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .playerChromeGlass(in: Capsule(style: .continuous), interactive: false)
                            .padding(.top, (isHUDVisible ? 64 : 18) + (coordinator.isHoldSpeedLocked && !isScreenLocked ? 42 : 0))
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // Center buffering orbital pill or smart error card
                if let err = coordinator.errorMessage {
                    let isBili = coordinator.currentRequest?.bilibiliContext != nil
                    let altEngine: PlayerEnginePreference = coordinator.activeEngineLabel == "FFmpeg" ? .avPlayer : .ffmpeg
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(KinoTheme.Palette.amber)
                        Text("播放失败")
                            .font(KinoTheme.Typography.sectionTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text(err)
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .frame(maxWidth: min(290, viewportWidth - 64))

                        HStack(spacing: 8) {
                            if isBili {
                                KinoAmberButton("兼容重试", icon: "play.circle") {
                                    coordinator.retryWithBilibiliMP4Fallback()
                                }
                                KinoGlassButton(altEngine.shortLabel, icon: "arrow.triangle.2.circlepath") {
                                    coordinator.switchEngine(altEngine)
                                }
                            } else {
                                KinoAmberButton("切 \(altEngine.shortLabel)", icon: "arrow.triangle.2.circlepath") {
                                    coordinator.switchEngine(altEngine)
                                }
                                KinoGlassButton("重连", icon: "arrow.clockwise") {
                                    coordinator.reloadCurrentStream()
                                }
                            }
                            KinoGlassButton("关闭") {
                                onClose()
                            }
                        }
                    }
                    .padding(18)
                    .playerChromeGlass(in: RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous), interactive: false)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
                } else if coordinator.isBuffering && !isHUDVisible {
                    HStack(spacing: 9) {
                        KinoOrbitSpinner(size: 16, lineWidth: 2.0)
                        if let speed = coordinator.bufferingSpeedText {
                            Text(speed)
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                        } else {
                            Text("缓冲中")
                                .font(KinoTheme.Typography.metaMedium)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .playerChromeGlass(in: Capsule(style: .continuous), interactive: false)
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.90).combined(with: .opacity))
                }

                // Screen-lock minimal unlock button OR full slim HUD bars
                if isScreenLocked {
                    if isHUDVisible {
                        HStack {
                            Button {
                                KinoHaptics.shared.lockEngage()
                                withAnimation(KinoTheme.Motion.snappy) {
                                    isScreenLocked = false
                                }
                                onInteraction()
                            } label: {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Circle())
                                    .playerChromeGlass(in: Circle())
                            }
                            .buttonStyle(.plain)
                            .padding(.leading, 16)
                            Spacer()
                        }
                        .transition(.opacity)
                    }
                } else if isHUDVisible {
                    ZStack {
                        // Left-edge vertically centered screen lock button
                        HStack {
                            Button {
                                KinoHaptics.shared.lockEngage()
                                withAnimation(KinoTheme.Motion.snappy) {
                                    isScreenLocked = true
                                }
                                onInteraction()
                            } label: {
                                Image(systemName: "lock.open")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Circle())
                                    .playerChromeGlass(in: Circle())
                            }
                            .buttonStyle(.plain)
                            .padding(.leading, isLandscape ? 18 : 14)

                            Spacer()
                        }

                        VStack(spacing: 0) {
                            topBar(viewportWidth: viewportWidth, isLandscape: isLandscape)
                            Spacer(minLength: 0)

                            // The buffering caption hangs below the cluster as an overlay: it must never change the
                            // cluster's layout height (that used to push the play/pause button up and down).
                            centerTransportCluster(isLandscape: isLandscape || viewportWidth >= 700)
                                .overlay(alignment: .bottom) {
                                    if coordinator.isBuffering {
                                        Text(coordinator.bufferingSpeedText ?? "缓冲中")
                                            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(.white.opacity(0.88))
                                            .shadow(color: .black.opacity(0.7), radius: 2, y: 1)
                                            .fixedSize()
                                            .offset(y: 16)
                                            .allowsHitTesting(false)
                                            .transition(.opacity)
                                    }
                                }

                            Spacer(minLength: 0)

                            if let req = coordinator.currentRequest, req.introSkipSeconds > 0 {
                                PlayerIntroSkipBanner(
                                    timeline: coordinator.timelineState,
                                    introSkipSeconds: req.introSkipSeconds
                                ) {
                                    coordinator.skipIntro()
                                    onInteraction()
                                }
                            }

                            bottomFloatingControls(viewportWidth: viewportWidth, isLandscape: isLandscape)
                        }
                        .frame(width: viewportWidth)
                    }
                    .transition(.opacity)
                }

                // Native in-HUD floating speed selector (avoids iOS compact-landscape UIKit popover stretch/displacement)
                if showSpeedPicker && isHUDVisible && !isScreenLocked {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(KinoTheme.Motion.snappy) {
                                showSpeedPicker = false
                            }
                            onInteraction()
                        }
                        .zIndex(24)

                    VStack {
                        Spacer(minLength: 0)
                        HStack {
                            Spacer(minLength: 0)
                            speedQuickPicker
                                .frame(maxWidth: max(220, viewportWidth - (isLandscape ? 44 : 32)), alignment: .trailing)
                        }
                        .padding(.horizontal, isLandscape ? 22 : 16)
                        .padding(.bottom, isLandscape ? 92 : 98)
                    }
                    .zIndex(25)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(width: hudGeo.size.width, height: hudGeo.size.height)
            .animation(KinoTheme.Motion.snappy, value: coordinator.isBuffering)
            .animation(KinoTheme.Motion.snappy, value: coordinator.toastBanner)
            .animation(KinoTheme.Motion.snappy, value: showSpeedPicker)
        }
        .onChange(of: isHUDVisible) { visible in
            if !visible && showSpeedPicker {
                showSpeedPicker = false
            }
        }
        .onChange(of: isScreenLocked) { locked in
            if locked && showSpeedPicker {
                showSpeedPicker = false
            }
        }
        .onChange(of: activeDrawer) { drawer in
            danmuEngine.shouldPublishRenderStats = (drawer == .danmu) || showTelemetryOverlay
            isTransientControlOpen = drawer != nil || showSpeedPicker
        }
        .onChange(of: showSpeedPicker) { _ in
            isTransientControlOpen = activeDrawer != nil || showSpeedPicker
            if showSpeedPicker { onInteraction() }
        }
        .onChange(of: scrubPreviewTime) { preview in
            isTransientControlOpen = activeDrawer != nil || showSpeedPicker || preview != nil
        }
        .sheet(item: $activeDrawer) { drawer in
            drawerContent(for: drawer)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Unified Cinema Top Chrome

    private func topBar(viewportWidth: CGFloat, isLandscape: Bool) -> some View {
        let compact = !isLandscape || viewportWidth < 520
        let title = [coordinator.currentRequest?.title, coordinator.currentRequest?.subtitle.map { KinoEpisodeTitle.clean($0) }]
            .compactMap { value -> String? in
                guard let value, !value.isEmpty else { return nil }
                return value
            }
            .joined(separator: " · ")

        return KinoGlassGroup(spacing: isLandscape ? 10 : 8) {
            HStack(spacing: isLandscape ? 10 : 8) {
                Button {
                    KinoHaptics.shared.tap()
                    onClose()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .playerChromeGlass(in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                .fixedSize()
                .zIndex(30)

                Text(title.isEmpty ? "Lgerkino" : title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .shadow(color: .black.opacity(0.65), radius: 3, y: 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .allowsHitTesting(false)
                    .layoutPriority(0)

                angelLiveFollowButton

                playerTopChromeCapsule(compact: compact, isLandscape: isLandscape)
                    .fixedSize()
            }
        }
        .padding(.horizontal, isLandscape ? 20 : 16)
        .padding(.top, 8)
        .frame(width: viewportWidth)
        .zIndex(20)
    }

    @ViewBuilder
    private var angelLiveFollowButton: some View {
        if case .angelLive(let pluginKey, let platform, let platformName, let roomId, let userId, let anchorName, _, _, _) = coordinator.currentRequest?.liveContext {
            let followed = container.store.isLiveStreamerFollowed(platform: platform, roomId: roomId)
            Button {
                KinoHaptics.shared.selection()
                let nowFollowed = container.store.toggleFollowLiveStreamer(
                    pluginKey: pluginKey,
                    platform: platform,
                    platformName: platformName,
                    roomId: roomId,
                    userId: userId,
                    userName: anchorName,
                    roomTitle: coordinator.currentRequest?.title ?? anchorName
                )
                if nowFollowed {
                    withAnimation(KinoTheme.Motion.bouncy) { followHeartPop = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                        withAnimation(KinoTheme.Motion.snappy) { followHeartPop = false }
                    }
                }
                coordinator.showToast(nowFollowed ? "已关注 \(anchorName)" : "已取消关注")
                onInteraction()
            } label: {
                Image(systemName: followed ? "heart.fill" : "heart")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(followed ? KinoTheme.Palette.liveRed : .white)
                    .scaleEffect(followHeartPop ? 1.32 : 1.0)
                    .frame(width: 36, height: 36)
                    .playerChromeGlass(in: Circle())
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        }
    }

    private func playerTopChromeCapsule(compact: Bool, isLandscape: Bool) -> some View {
        HStack(spacing: 1) {
            if !compact {
                PlayerSystemStatusCluster()
                    .padding(.horizontal, 6)

                Rectangle()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: 0.5, height: 20)
            }

            playerChromeIcon("airplayvideo", active: castManager.activeDevice != nil) {
                castManager.startDiscovery()
                activeDrawer = .cast
            }

            if coordinator.isPiPPossible {
                playerChromeIcon(coordinator.isPiPActive ? "pip.exit" : "pip.enter", active: coordinator.isPiPActive) {
                    coordinator.togglePiP()
                }
            }

            if !compact {
                playerChromeIcon("aspectratio", active: coordinator.aspectMode != .fit) {
                    coordinator.cycleAspectMode()
                }
            }

            playerChromeIcon(
                danmuEngine.settings.enabled ? "captions.bubble.fill" : "captions.bubble",
                active: danmuEngine.settings.enabled
            ) {
                activeDrawer = .danmu
            }

            playerChromeIcon(
                coordinator.subtitleTracks.isEmpty && coordinator.audioTracks.isEmpty && !subtitleManager.hasSubtitle ? "text.bubble" : "text.bubble.fill",
                active: !coordinator.subtitleTracks.isEmpty || !coordinator.audioTracks.isEmpty || subtitleManager.hasSubtitle
            ) {
                activeDrawer = .tracks
            }

            playerChromeIcon("rectangle.portrait.rotate", active: false) {
                orientation.toggleOrientation(currentlyLandscape: isLandscape)
            }

            playerChromeIcon("gearshape.fill", active: showTelemetryOverlay) {
                activeDrawer = .settings
            }
        }
        .padding(3)
        .playerChromeGlass(in: Capsule(style: .continuous))
    }

    private func playerChromeIcon(_ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
            onInteraction()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? KinoTheme.Palette.amberBright : Color.white.opacity(0.94))
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.90, triggerHaptic: false))
    }

    private func centerTransportCluster(isLandscape: Bool) -> some View {
        let isLive = coordinator.currentRequest?.isLive == true
        let sideSize: CGFloat = isLandscape ? 56 : 46
        let mainSize: CGFloat = isLandscape ? 72 : 60

        return KinoGlassGroup(spacing: isLandscape ? 36 : 26) {
            HStack(spacing: isLandscape ? 36 : 26) {
                if !isLive {
                    Button {
                        KinoHaptics.shared.soft()
                        withAnimation(KinoTheme.Motion.bouncy) { skipBackSpin = -28 }
                        coordinator.seekBy(delta: -10)
                        onInteraction()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            withAnimation(KinoTheme.Motion.snappy) { skipBackSpin = 0 }
                        }
                    } label: {
                        Image(systemName: "gobackward.10")
                            .font(.system(size: isLandscape ? 22 : 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .rotationEffect(.degrees(skipBackSpin))
                            .frame(width: sideSize, height: sideSize)
                            .contentShape(Circle())
                            .playerChromeGlass(in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    KinoHaptics.shared.tap()
                    coordinator.togglePlayPause()
                    onInteraction()
                } label: {
                    ZStack {
                        if coordinator.isBuffering {
                            KinoOrbitSpinner(size: mainSize + 14, lineWidth: 2.2)
                        }
                        // Only the glyph changes; the glass disc keeps its identity and position. (Re-creating the
                        // whole disc with .id + a scale transition made the iOS 26 glass container re-morph it,
                        // which looked like the button jumping.)
                        Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(color: Color.black.opacity(0.28), radius: 2, y: 1)
                            .modifier(KinoSymbolReplaceTransition())
                            .offset(x: coordinator.isPlaying ? 0 : 2)
                            .animation(KinoTheme.Motion.snappy, value: coordinator.isPlaying)
                            .frame(width: mainSize, height: mainSize)
                            .contentShape(Circle())
                            .playerChromeGlass(in: Circle())
                    }
                    .frame(width: mainSize + 18, height: mainSize + 18)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)

                if !isLive {
                    Button {
                        KinoHaptics.shared.soft()
                        withAnimation(KinoTheme.Motion.bouncy) { skipForwardSpin = 28 }
                        coordinator.seekBy(delta: 10)
                        onInteraction()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            withAnimation(KinoTheme.Motion.snappy) { skipForwardSpin = 0 }
                        }
                    } label: {
                        Image(systemName: "goforward.10")
                            .font(.system(size: isLandscape ? 22 : 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .rotationEffect(.degrees(skipForwardSpin))
                            .frame(width: sideSize, height: sideSize)
                            .contentShape(Circle())
                            .playerChromeGlass(in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Floating Cinema Bottom Chrome

    private func bottomFloatingControls(viewportWidth: CGFloat, isLandscape: Bool) -> some View {
        let isLive = coordinator.currentRequest?.isLive == true
        let horizontalPadding: CGFloat = isLandscape ? 22 : 16

        return VStack(spacing: 8) {
            if (isLandscape || viewportWidth >= 700) && !isLive && !coordinator.metrics.technicalSpecificationTags.isEmpty {
                HStack {
                    Spacer(minLength: 0)
                    Text(coordinator.metrics.technicalSpecificationTags.joined(separator: "   "))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.72), radius: 3, y: 1)
                }
            }

            KinoGlassGroup(spacing: isLandscape ? 10 : 6) {
                HStack(spacing: isLandscape ? 10 : 6) {
                    PlayerTimePillView(
                        timeline: coordinator.timelineState,
                        isLive: isLive,
                        compact: viewportWidth < 600,
                        previewTime: scrubPreviewTime
                    )

                    Spacer(minLength: 4)

                    playerActionCapsule(isLive: isLive, compact: viewportWidth < 600)
                }
            }

            if !isLive {
                PlayerCinemaScrubberBar(
                    timeline: coordinator.timelineState,
                    previewTime: $scrubPreviewTime,
                    onSeekCommit: { target in
                        coordinator.seek(to: target, autoPlay: coordinator.isPlaying)
                        KinoHaptics.shared.soft()
                        onInteraction()
                    },
                    onScrubInteract: onInteraction
                )
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.bottom, isLandscape ? 10 : 12)
    }

    private func playerActionCapsule(isLive: Bool, compact: Bool = false) -> some View {
        let itemHPad: CGFloat = compact ? 9 : 12
        return HStack(spacing: 0) {
            if !isLive {
                Button {
                    KinoHaptics.shared.selection()
                    withAnimation(KinoTheme.Motion.snappy) {
                        showSpeedPicker.toggle()
                    }
                    onInteraction()
                } label: {
                    Text(abs(coordinator.playbackRate - 1.0) < 0.01
                         ? "倍速"
                         : Self.formattedSpeedLabel(coordinator.playbackRate))
                        .font(.system(size: 12.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle((showSpeedPicker || abs(coordinator.playbackRate - 1.0) >= 0.01)
                                         ? KinoTheme.Palette.amberBright
                                         : Color.white.opacity(0.95))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, itemHPad)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if let liveLabel = coordinator.currentRequest?.liveContext?.currentQualityLabel {
                actionDivider
                Button {
                    activeDrawer = .liveStream
                    onInteraction()
                } label: {
                    Text(liveLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, itemHPad)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if let biliCtx = coordinator.currentRequest?.bilibiliContext {
                actionDivider
                Button {
                    activeDrawer = .bilibiliStream
                    onInteraction()
                } label: {
                    Text(compactQualityLabel(biliCtx.activeQualityLabel))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, itemHPad)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if let eps = coordinator.currentRequest?.episodes, eps.count > 1 {
                actionDivider
                Button {
                    activeDrawer = .episodes
                    onInteraction()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: 12, weight: .semibold))
                        Text("选集")
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, itemHPad)
                    .frame(height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if coordinator.hasNextEpisode {
                actionDivider
                Button {
                    KinoHaptics.shared.tap()
                    _ = coordinator.playNextEpisode()
                    onInteraction()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: compact ? 34 : 38, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一集")
            }
        }
        .padding(.horizontal, 3)
        .fixedSize(horizontal: true, vertical: false)
        .playerChromeGlass(in: Capsule(style: .continuous))
    }

    private var actionDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
            .frame(width: 0.5, height: 18)
    }

    private var speedQuickPicker: some View {
        let pills = HStack(spacing: 6) {
            ForEach(speedPresets, id: \.self) { rate in
                let selected = abs(coordinator.playbackRate - rate) < 0.01
                Button {
                    KinoHaptics.shared.selection()
                    coordinator.setPlaybackRate(rate)
                    withAnimation(KinoTheme.Motion.snappy) {
                        showSpeedPicker = false
                    }
                    onInteraction()
                } label: {
                    Text(Self.formattedSpeedLabel(rate))
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(selected ? Color(hex: 0x101012) : Color.white.opacity(0.92))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(
                            selected ? KinoTheme.Palette.amberBright : Color.white.opacity(0.10),
                            in: Capsule(style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)

        return ViewThatFits(in: .horizontal) {
            pills
            ScrollView(.horizontal, showsIndicators: false) {
                pills
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .playerChromeGlass(in: Capsule(style: .continuous))
        .shadow(color: Color.black.opacity(0.36), radius: 14, x: 0, y: 6)
    }

    private static func formattedSpeedLabel(_ rate: Float) -> String {
        let roundedHundredths = (Double(rate) * 100).rounded() / 100
        if abs(roundedHundredths.truncatingRemainder(dividingBy: 0.25)) < 0.001,
           abs(roundedHundredths.truncatingRemainder(dividingBy: 0.5)) >= 0.001 {
            return String(format: "%.2fx", roundedHundredths)
        }
        return String(format: "%.1fx", roundedHundredths)
    }

    private func compactQualityLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["高清 ", "超清 ", "流畅 ", "清晰 "] {
            if trimmed.hasPrefix(prefix) {
                return String(trimmed.dropFirst(prefix.count))
            }
        }
        return trimmed
    }

    private func hudCapsulePill(
        title: String,
        icon: String? = nil,
        highlighted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            KinoHaptics.shared.selection()
            action()
            onInteraction()
        } label: {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(highlighted ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary.opacity(0.92))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                Capsule(style: .continuous)
                    .fill(highlighted ? KinoTheme.Palette.amberGlow : Color.white.opacity(0.08))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(highlighted ? KinoTheme.Palette.amberStroke : Color.white.opacity(0.10), lineWidth: 0.5)
                    }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
    }

    // MARK: - Live Telemetry Floating Panel

    private var telemetryFloatingCard: some View {
        let m = coordinator.metrics
        let video = [
            m.videoCodec == "—" ? "" : m.videoCodec.uppercased(),
            m.resolution == "—" ? "" : m.resolution,
            m.sourceFPS > 0.5 ? String(format: "%.2f fps", m.sourceFPS) : ""
        ]
        .filter { !$0.isEmpty }
        .joined(separator: " · ")

        let audio = m.audioDescription.isEmpty
            ? (coordinator.audioTracks.first(where: \.isSelected)?.title ?? "")
            : m.audioDescription

        var rateParts: [String] = []
        if !m.bitrateMbpsText.isEmpty { rateParts.append("码率 \(m.bitrateMbpsText)") }
        if !m.downloadSpeedText.isEmpty { rateParts.append("下载 \(m.downloadSpeedText)") }
        let rate = rateParts.joined(separator: " · ")

        let storage = !m.fileSizeText.isEmpty
            ? "文件大小 \(m.fileSizeText)"
            : String(format: "缓冲 %.1fs · %@", m.bufferDuration, m.hwDecodeLabel)

        return VStack(alignment: .leading, spacing: 5.5) {
            telemetryLine("film", video.isEmpty ? m.engineName : video)
            if !audio.isEmpty {
                telemetryLine("waveform", audio)
            }
            if !rate.isEmpty {
                telemetryLine("gauge.with.dots.needle.33percent", rate)
            }
            telemetryLine("doc", storage)
            #if canImport(UIKit)
            if let enhancement = enhancementTelemetryText {
                telemetryLine("sparkles", enhancement, lines: 2)
            }
            #endif
            if !m.stallSummary.isEmpty {
                telemetryLine("exclamationmark.triangle", m.stallSummary, lines: 2)
            }
        }
        .foregroundStyle(.white.opacity(0.94))
        .padding(.top, 2)
        .shadow(color: .black.opacity(0.78), radius: 3, y: 1)
    }

    #if canImport(UIKit)
    /// Interpolation / enhancement state: engine, active stages, real output fps, processing cost, late frames,
    /// and how many source pairs were shown without synthesized frames.
    private var enhancementTelemetryText: String? {
        let config = container.videoEnhancementConfig
        guard config.anyFrameProcessingEnabled else { return nil }
        let engine = coordinator.activeEngineLabel == "AVPlayer" ? "AV" : "FF"
        let st = videoEnhancer.status
        guard st.active else {
            if !videoEnhancer.isAttachedToAVPlayer { return "\(engine) · 增强未接入" }
            if !st.engineNote.isEmpty { return "\(engine) · 补帧未生效：\(st.engineNote)" }
            return "\(engine) · 增强待机（等待画面 / HDR片源 / 低电量）"
        }
        var parts = [engine]
        if !st.backendTag.isEmpty { parts.append(st.backendTag) }
        if st.isSmoothing {
            parts.append(String(format: "输出%.0ffps", st.outputFPS))
            parts.append("保持\(st.heldPercent)%")
        }
        if !st.isSmoothing && !st.engineNote.isEmpty { parts.append("补帧：\(st.engineNote)") }
        parts.append("耗时\(st.processMs)ms")
        parts.append("迟到\(st.lateFramesPerSec)/s")
        return parts.joined(separator: " · ")
    }
    #endif

    private func telemetryLine(_ icon: String, _ value: String, lines: Int = 1) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .frame(width: 14)
            Text(value)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .lineLimit(lines)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func hudIconButton(icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
            onInteraction()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                .frame(width: 36, height: 36)
                .kinoGlassCard(cornerRadius: 18, tintOpacity: 0.60, highlighted: active)
                .contentShape(Circle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.90, triggerHaptic: false))
    }

    // MARK: - Sheet Drawers (Minimalist, Zero Clutter)

    @ViewBuilder
    private func drawerContent(for drawer: PlayerDrawer) -> some View {
        ZStack {
            ObsidianBackdrop(accentIntensity: 0.6)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    switch drawer {
                    case .danmu:
                        danmuSettingsSheet
                    case .tracks:
                        tracksSheet
                    case .cast:
                        castSheet
                    case .settings:
                        playbackSettingsSheet
                    case .episodes:
                        episodesSheet
                    case .liveStream:
                        liveStreamPickerSheet
                    case .bilibiliStream:
                        bilibiliStreamPickerSheet
                    }
                }
                .padding(20)
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Minimalist Danmaku Sheet

    private var danmuSettingsSheet: some View {
        let isLive = coordinator.currentRequest?.isLive == true
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                KinoSectionHeader("弹幕", badge: danmuEngine.activeBulletCount > 0 ? "\(danmuEngine.activeBulletCount)" : nil)
                Button {
                    KinoHaptics.shared.selection()
                    let servers = danmuEngine.settings.servers
                    let words = danmuEngine.settings.blockWords
                    var reset = DanmuSettings.default
                    reset.servers = servers
                    reset.blockWords = words
                    danmuEngine.settings = reset
                    coordinator.showToast("已恢复默认")
                } label: {
                    Text("重置")
                        .font(KinoTheme.Typography.micro)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(KinoTheme.Palette.surfaceElevated, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            danmuLivePreviewCard

            if liveDanmuService.status.state != .idle {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(liveDanmuService.status.label)
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        // Show the real failure reason (plugin error / network) instead of only "连接失败".
                        if let reason = liveDanmuService.status.error, !reason.isEmpty {
                            Text(reason)
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                    if liveDanmuService.status.count > 0 {
                        KinoTelemetryBadge("\(liveDanmuService.status.count)", tone: .online)
                    }
                    if liveDanmuService.status.state != .unsupported {
                        KinoGlassButton("重连", icon: "arrow.clockwise") {
                            Task { _ = await liveDanmuService.reconnect() }
                        }
                    }
                }
                .padding(12)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
            }

            // Master switch + 4 Presets
            VStack(alignment: .leading, spacing: 10) {
                Toggle("显示弹幕", isOn: $danmuEngine.settings.enabled)
                    .tint(KinoTheme.Palette.amber)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    danmuPresetChip("精简", icon: "moon.stars") {
                        applyDanmuPreset(fontSize: 16, opacity: 0.70, speed: 0.9, area: 0.25, pos: .top, density: 0.45, spacing: 10, bold: false, stroke: 1.0, colorful: false)
                    }
                    danmuPresetChip("标准", icon: "film") {
                        applyDanmuPreset(fontSize: 20, opacity: 0.85, speed: 1.0, area: 0.50, pos: .top, density: 0.80, spacing: 8, bold: true, stroke: 1.5, colorful: true)
                    }
                    danmuPresetChip("直播", icon: "dot.radiowaves.left.and.right") {
                        applyDanmuPreset(fontSize: 19, opacity: 0.88, speed: 1.1, area: 0.50, pos: .top, density: 0.75, spacing: 8, bold: true, stroke: 1.8, colorful: true)
                    }
                    danmuPresetChip("满屏", icon: "flame") {
                        applyDanmuPreset(fontSize: 21, opacity: 0.95, speed: 1.2, area: 1.0, pos: .full, density: 1.0, spacing: 6, bold: true, stroke: 1.5, colorful: true)
                    }
                }
            }
            .padding(13)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)

            // Region & Area
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    ForEach(DanmuDisplayPosition.allCases, id: \.self) { pos in
                        let selected = danmuEngine.settings.displayPosition == pos
                        Button {
                            KinoHaptics.shared.selection()
                            danmuEngine.settings.displayPosition = pos
                            if pos == .full {
                                danmuEngine.settings.areaLimit = 1.0
                            }
                        } label: {
                            Text(pos.shortLabel)
                                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(selected ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(KinoTheme.Palette.surfaceElevated))
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }

                if danmuEngine.settings.displayPosition != .full {
                    HStack(spacing: 7) {
                        ForEach([(0.25, "1/4"), (0.5, "1/2"), (0.75, "3/4"), (1.0, "全屏")], id: \.0) { pair in
                            let selected = abs(danmuEngine.settings.areaLimit - pair.0) < 0.05
                            Button {
                                KinoHaptics.shared.selection()
                                danmuEngine.settings.areaLimit = pair.0
                            } label: {
                                Text(pair.1)
                                    .font(KinoTheme.Typography.metaMedium)
                                    .foregroundStyle(selected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .kinoGlassCard(cornerRadius: 8, tintOpacity: 0.72, highlighted: selected)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(13)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)

            // Type & Style Toggles
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                danmuToggleChip("滚动", isOn: $danmuEngine.settings.allowScroll)
                danmuToggleChip("顶部", isOn: $danmuEngine.settings.allowTop)
                danmuToggleChip("底部", isOn: $danmuEngine.settings.allowBottom)
                danmuToggleChip("彩色", isOn: $danmuEngine.settings.allowColorful)
                danmuToggleChip("加粗", isOn: $danmuEngine.settings.fontWeightBold)
                danmuToggleChip("防重叠", isOn: $danmuEngine.settings.antiOverlap)
            }
            .padding(13)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)

            // Sliders
            VStack(alignment: .leading, spacing: 12) {
                steppedSliderRow(title: "字号", valueLabel: "\(Int(danmuEngine.settings.fontSize))", value: $danmuEngine.settings.fontSize, range: 12...36, step: 1)
                steppedSliderRow(title: "透明度", valueLabel: "\(Int(danmuEngine.settings.opacity * 100))%", value: $danmuEngine.settings.opacity, range: 0.15...1.0, step: 0.05)
                steppedSliderRow(title: "速度", valueLabel: String(format: "%.1fx", danmuEngine.settings.speed), value: $danmuEngine.settings.speed, range: 0.4...2.2, step: 0.1)
                steppedSliderRow(title: "密度", valueLabel: "\(Int(danmuEngine.settings.density * 100))%", value: $danmuEngine.settings.density, range: 0.2...1.0, step: 0.05)
                steppedSliderRow(title: "行距", valueLabel: "\(Int(danmuEngine.settings.lineSpacing))", value: $danmuEngine.settings.lineSpacing, range: 2...24, step: 1)
                steppedSliderRow(title: "描边", valueLabel: String(format: "%.1f", danmuEngine.settings.strokeWidth), value: $danmuEngine.settings.strokeWidth, range: 0...3.0, step: 0.3)

                if !isLive {
                    steppedSliderRow(title: "偏移", valueLabel: String(format: "%+.1fs", danmuEngine.settings.timeOffset), value: $danmuEngine.settings.timeOffset, range: -15...15, step: 0.5)
                }
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)

            // Keyword Block
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("屏蔽词", text: $newBlockWord)
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(KinoTheme.Palette.surfaceElevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Button("添加") {
                        let trimmed = newBlockWord.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        if !danmuEngine.settings.blockWords.contains(trimmed) {
                            danmuEngine.settings.blockWords.append(trimmed)
                        }
                        newBlockWord = ""
                        KinoHaptics.shared.tap()
                    }
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(Color(hex: 0x0B0C10))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(KinoTheme.Palette.amberButtonGradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }

                if !danmuEngine.settings.blockWords.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(danmuEngine.settings.blockWords, id: \.self) { word in
                                HStack(spacing: 4) {
                                    Text(word)
                                        .font(KinoTheme.Typography.micro)
                                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                                    Button {
                                        danmuEngine.settings.blockWords.removeAll { $0 == word }
                                        KinoHaptics.shared.soft()
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(KinoTheme.Palette.surfaceElevated, in: Capsule())
                            }
                        }
                    }
                }
            }
            .padding(13)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
        }
    }

    private var danmuLivePreviewCard: some View {
        let s = danmuEngine.settings
        let previewFont = Font.system(size: max(11, min(22, s.fontSize * 0.78)), weight: s.fontWeightBold ? .bold : .medium)
        let activeFraction = s.displayPosition == .full ? 1.0 : s.areaLimit

        return GeometryReader { geo in
            let bandH = geo.size.height * activeFraction
            let bandOffsetY: CGFloat = {
                switch s.displayPosition {
                case .top, .full: return 0
                case .middle: return (geo.size.height - bandH) * 0.5
                case .bottom: return geo.size.height - bandH
                }
            }()

            ZStack(alignment: .topLeading) {
                LinearGradient(
                    colors: [Color(hex: 0x111520), Color(hex: 0x0A0C12), Color(hex: 0x161924)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Rectangle()
                    .fill(KinoTheme.Palette.amber.opacity(0.08))
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(KinoTheme.Palette.amber.opacity(0.35)).frame(height: 0.8)
                    }
                    .frame(width: geo.size.width, height: bandH)
                    .offset(y: bandOffsetY)

                VStack(alignment: .leading, spacing: max(2, s.lineSpacing * 0.45)) {
                    Text("实时预览 · 120Hz")
                        .font(previewFont)
                        .foregroundStyle(Color.white)
                    Text("前方高能 666666")
                        .font(previewFont)
                        .foregroundStyle(s.allowColorful ? KinoTheme.Palette.amberBright : Color.white)
                        .padding(.leading, 48)
                    if activeFraction >= 0.45 {
                        Text("4K HDR 丝滑起飞")
                            .font(previewFont)
                            .foregroundStyle(s.allowColorful ? Color(hex: 0x7CE3B4) : Color.white)
                            .padding(.leading, 18)
                    }
                }
                .shadow(color: .black.opacity(s.strokeWidth > 0.05 ? 0.95 : 0.45), radius: max(1, s.strokeWidth * 1.1), x: 0, y: 1)
                .opacity(s.enabled ? s.opacity : 0.2)
                .padding(.horizontal, 12)
                .padding(.top, bandOffsetY + 6)
            }
        }
        .frame(height: 78)
        .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous)
                .strokeBorder(KinoTheme.Palette.hairlineStrong, lineWidth: 0.6)
        }
    }

    private func danmuPresetChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.68)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
    }

    private func danmuToggleChip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            KinoHaptics.shared.selection()
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(isOn.wrappedValue ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textTertiary.opacity(0.4))
                    .frame(width: 5.5, height: 5.5)
                Text(title)
                    .font(.system(size: 11.5, weight: isOn.wrappedValue ? .semibold : .regular))
                    .foregroundStyle(isOn.wrappedValue ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textTertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .kinoGlassCard(cornerRadius: 9, tintOpacity: 0.68, highlighted: isOn.wrappedValue)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
    }

    private func applyDanmuPreset(
        fontSize: Double,
        opacity: Double,
        speed: Double,
        area: Double,
        pos: DanmuDisplayPosition,
        density: Double,
        spacing: Double,
        bold: Bool,
        stroke: Double,
        colorful: Bool
    ) {
        danmuEngine.settings.enabled = true
        danmuEngine.settings.fontSize = fontSize
        danmuEngine.settings.opacity = opacity
        danmuEngine.settings.speed = speed
        danmuEngine.settings.areaLimit = area
        danmuEngine.settings.displayPosition = pos
        danmuEngine.settings.density = density
        danmuEngine.settings.lineSpacing = spacing
        danmuEngine.settings.fontWeightBold = bold
        danmuEngine.settings.strokeWidth = stroke
        danmuEngine.settings.allowColorful = colorful
        coordinator.showToast("已切换弹幕预设")
    }

    private func steppedSliderRow(
        title: String,
        valueLabel: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
                HStack(spacing: 8) {
                    Button {
                        KinoHaptics.shared.soft()
                        value.wrappedValue = max(range.lowerBound, ((value.wrappedValue - step) / step).rounded() * step)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(KinoTheme.Palette.surfaceElevated, in: Circle())
                    }
                    .buttonStyle(.plain)

                    Text(valueLabel)
                        .font(KinoTheme.Typography.telemetry)
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                        .frame(minWidth: 44, alignment: .center)

                    Button {
                        KinoHaptics.shared.soft()
                        value.wrappedValue = min(range.upperBound, ((value.wrappedValue + step) / step).rounded() * step)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(KinoTheme.Palette.surfaceElevated, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Slider(value: value, in: range, step: step)
                .tint(KinoTheme.Palette.amber)
        }
    }

    // MARK: - Tracks Sheet

    private var tracksSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            KinoSectionHeader("音轨", badge: "\(coordinator.audioTracks.count)")
            if coordinator.audioTracks.isEmpty {
                Text("暂无可选音轨")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
            } else {
                ForEach(coordinator.audioTracks) { track in
                    trackOptionRow(track)
                }
            }

            KinoSectionHeader("字幕", badge: "\(coordinator.subtitleTracks.count)", actionTitle: "关闭") {
                coordinator.disableSubtitles()
            }
            if coordinator.subtitleTracks.isEmpty {
                Text("暂无内封字幕")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
            } else {
                ForEach(coordinator.subtitleTracks) { track in
                    trackOptionRow(track)
                }
            }

            Divider()
                .overlay(KinoTheme.Palette.textTertiary.opacity(0.3))
                .padding(.vertical, 4)

            // External / online / AI-translated subtitles rendered by Lgerkino's own overlay
            SubtitlePanelSection(
                context: SubtitlePanelContext.from(
                    request: coordinator.currentRequest,
                    speechSource: coordinator.speechAudioSource
                )
            )
        }
    }

    private func trackOptionRow(_ track: PlaybackTrackOption) -> some View {
        Button {
            coordinator.selectTrack(track)
        } label: {
            HStack {
                Text(track.title)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(track.isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                Spacer()
                if let lang = track.language {
                    KinoTelemetryBadge(lang.uppercased(), tone: .neutral)
                }
                if track.isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(KinoTheme.Palette.amber)
                }
            }
            .padding(12)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.68, highlighted: track.isSelected)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
    }

    // MARK: - Cast Sheet

    private var castSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("AirPlay")
                    .font(KinoTheme.Typography.sectionTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
                #if canImport(UIKit)
                AirPlayRoutePickerButton()
                    .frame(width: 40, height: 40)
                #endif
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)

            KinoSectionHeader("DLNA", badge: castManager.isScanning ? "扫描中" : "\(castManager.discoveredDevices.count)", actionTitle: "刷新") {
                castManager.startDiscovery()
            }

            if let active = castManager.activeDevice {
                VStack(alignment: .leading, spacing: 10) {
                    KinoTelemetryBadge(active.friendlyName, tone: .online, showDot: true)
                    HStack(spacing: 10) {
                        KinoGlassButton("暂停", icon: "pause.fill") { Task { await castManager.pauseRemote() } }
                        KinoGlassButton("继续", icon: "play.fill") { Task { await castManager.resumeRemote() } }
                        KinoGlassButton("断开", icon: "xmark") { Task { await castManager.stopRemote() } }
                    }
                }
                .padding(14)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78, highlighted: true)
            }

            ForEach(castManager.discoveredDevices) { device in
                Button {
                    guard let req = coordinator.currentRequest else { return }
                    Task { await castManager.cast(url: req.url, title: req.title, to: device) }
                } label: {
                    HStack {
                        Image(systemName: "tv")
                            .foregroundStyle(KinoTheme.Palette.amber)
                        Text(device.friendlyName)
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Spacer()
                        Image(systemName: "paperplane.circle.fill")
                            .foregroundStyle(KinoTheme.Palette.amber)
                    }
                    .padding(12)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.68)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
            }
        }
    }

    // MARK: - Playback Settings Sheet

    private var playbackSettingsSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            KinoSectionHeader("倍速")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(speedPresets, id: \.self) { rate in
                    let active = abs(coordinator.playbackRate - rate) < 0.01
                    Button {
                        KinoHaptics.shared.selection()
                        coordinator.setPlaybackRate(rate)
                    } label: {
                        Text(String(format: "%.2gx", rate))
                            .font(KinoTheme.Typography.telemetry)
                            .foregroundStyle(active ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(active ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(KinoTheme.Palette.surfaceElevated))
                            }
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                }
            }

            KinoSectionHeader("画面")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(VideoAspectMode.allCases) { mode in
                    let active = coordinator.aspectMode == mode
                    Button {
                        KinoHaptics.shared.selection()
                        coordinator.setAspectMode(mode)
                    } label: {
                        Text(mode.shortLabel)
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(active ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.72, highlighted: active)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                }
            }

            KinoSectionHeader("画质增强与补帧", badge: enhancementStatusBadge)
            VStack(spacing: 10) {
                Toggle(isOn: $container.smartFrameInterpolation60FPS) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("智能补帧")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("24/25fps 片源补到 30fps；设备够快时自动升到 60fps 均匀节拍，发热或跟不上时自动降级")
                            .font(KinoTheme.Typography.micro)
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                    }
                }
                .tint(KinoTheme.Palette.amber)

                Divider().overlay(KinoTheme.Palette.hairlineSubtle)

                Toggle(isOn: $container.nativeQualityEnhancement) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("原生画质增强")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("Apple 视频超分辨率 / Metal 自适应锐化增强细节清晰度")
                            .font(KinoTheme.Typography.micro)
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                    }
                }
                .tint(KinoTheme.Palette.amber)

                Divider().overlay(KinoTheme.Palette.hairlineSubtle)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("SDR 转 HLG HDR")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Spacer()
                        Text(container.sdrToHDREnabled ? "强度：\(container.hdrEnhancementStrength.title) (~\(container.hdrEnhancementStrength.peakNits) nit)" : "已关闭")
                            .font(KinoTheme.Typography.micro)
                            .foregroundStyle(container.sdrToHDREnabled ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textTertiary)
                    }
                    HStack(spacing: 6) {
                        hdrPresetChip(title: "关闭", active: !container.sdrToHDREnabled) {
                            container.sdrToHDREnabled = false
                        }
                        ForEach(VideoHDRStrength.allCases) { strength in
                            hdrPresetChip(
                                title: strength.title,
                                active: container.sdrToHDREnabled && container.hdrEnhancementStrength == strength
                            ) {
                                container.hdrEnhancementStrength = strength
                                container.sdrToHDREnabled = true
                            }
                        }
                    }
                }

                Divider().overlay(KinoTheme.Palette.hairlineSubtle)

                Toggle(isOn: $container.proMotion120HzEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("120Hz ProMotion 高刷同步")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text(String(format: "硬件上限 %dHz · 当前实测 %.0fHz", proMotion.hardwareMaxHz, proMotion.measuredHz))
                            .font(KinoTheme.Typography.micro)
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                    }
                }
                .tint(KinoTheme.Palette.amber)

                #if canImport(UIKit)
                if container.videoEnhancementConfig.anyFrameProcessingEnabled && !videoEnhancer.isAttachedToAVPlayer {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                        Text("播放器尚未就绪，补帧与画质增强会在画面开始播放后自动接入")
                            .font(KinoTheme.Typography.micro)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                #endif
            }
            .padding(13)
            .kinoGlassCard(cornerRadius: 12, tintOpacity: 0.72)

            KinoSectionHeader("内核", badge: coordinator.enginePreference == .auto ? "自动 · \(coordinator.activeEngineLabel)" : coordinator.activeEngineLabel)
            HStack(spacing: 8) {
                ForEach(PlayerEnginePreference.allCases) { engine in
                    let active = coordinator.enginePreference == engine
                    Button {
                        KinoHaptics.shared.selection()
                        coordinator.switchEngine(engine)
                    } label: {
                        Text(engine.shortLabel)
                            .font(.system(size: 13, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.72, highlighted: active)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                }
            }

            Toggle("实时参数浮窗", isOn: $showTelemetryOverlay)
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .tint(KinoTheme.Palette.amber)
                .padding(13)
                .kinoGlassCard(cornerRadius: 12, tintOpacity: 0.68)
        }
    }

    private var enhancementStatusBadge: String {
        #if canImport(UIKit)
        let st = videoEnhancer.status
        if st.active {
            if st.isSmoothing && st.outputFPS > 1 {
                return String(format: "运行中 · %.0f FPS", st.outputFPS)
            }
            return st.backendTag.isEmpty ? "运行中" : st.backendTag
        }
        #endif
        return VideoEnhancementCapabilities.engineCapabilityBadge
    }

    private func hdrPresetChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.selection()
            action()
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(active ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(KinoTheme.Palette.surfaceElevated))
                }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
    }

    // MARK: - Episodes Sheet

    private var episodesSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            let episodes = coordinator.currentRequest?.episodes ?? []
            let activeIdx = coordinator.currentRequest?.currentEpisodeIndex ?? 0
            KinoSectionHeader("选集", badge: "\(episodes.count)")

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Array(episodes.enumerated()), id: \.element.id) { idx, ep in
                    let isCurrent = idx == activeIdx
                    Button {
                        KinoHaptics.shared.tap()
                        coordinator.selectEpisode(at: idx)
                        activeDrawer = nil
                    } label: {
                        HStack(spacing: 5) {
                            if isCurrent {
                                KinoPlayingWaveView(height: 10)
                            }
                            Text(KinoEpisodeTitle.compact(ep.title))
                                .font(KinoTheme.Typography.metaMedium)
                                .foregroundStyle(isCurrent ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 8)
                        .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.72, highlighted: isCurrent)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                }
            }
        }
    }

    // MARK: - Live Stream Picker Sheet

    @ViewBuilder
    private var liveStreamPickerSheet: some View {
        if let liveCtx = coordinator.currentRequest?.liveContext {
            switch liveCtx {
            case .iptv(_, _, _, let channelName, _, let lines, let activeIdx, _):
                VStack(alignment: .leading, spacing: 12) {
                    KinoSectionHeader(channelName, badge: "\(lines.count)")
                    ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                        let isCurrent = idx == activeIdx
                        let title = (line.label?.isEmpty == false) ? line.label! : "线路 \(idx + 1)"
                        Button {
                            KinoHaptics.shared.tap()
                            coordinator.switchIPTVLine(to: idx)
                            activeDrawer = nil
                        } label: {
                            HStack(spacing: 10) {
                                Text(title)
                                    .font(KinoTheme.Typography.cardTitle)
                                    .foregroundStyle(isCurrent ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                Spacer()
                                if isCurrent {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(KinoTheme.Palette.amber)
                                }
                            }
                            .padding(12)
                            .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.72, highlighted: isCurrent)
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                    }
                }

            case .angelLive(_, _, let platformName, _, _, _, let routes, let activeRIdx, let activeQIdx):
                VStack(alignment: .leading, spacing: 16) {
                    KinoSectionHeader(platformName, badge: "\(routes.count)")

                    ForEach(Array(routes.enumerated()), id: \.offset) { rIdx, route in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(route.displayName)
                                .font(KinoTheme.Typography.metaMedium)
                                .foregroundStyle(rIdx == activeRIdx ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)

                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                                ForEach(Array(route.qualitys.enumerated()), id: \.offset) { qIdx, quality in
                                    let isCurrent = rIdx == activeRIdx && qIdx == activeQIdx
                                    Button {
                                        KinoHaptics.shared.tap()
                                        coordinator.selectAngelLiveQuality(routeIndex: rIdx, qualityIndex: qIdx)
                                        activeDrawer = nil
                                    } label: {
                                        Text(quality.title)
                                            .font(KinoTheme.Typography.metaMedium)
                                            .foregroundStyle(isCurrent ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                            .lineLimit(1)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .padding(.horizontal, 6)
                                            .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.72, highlighted: isCurrent)
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Bilibili Quality & Interaction Sheet

    @ViewBuilder
    private var bilibiliStreamPickerSheet: some View {
        if let biliCtx = coordinator.currentRequest?.bilibiliContext {
            VStack(alignment: .leading, spacing: 18) {
                if !biliCtx.bvid.isEmpty {
                    HStack(spacing: 8) {
                        KinoGlassButton("点赞", icon: "hand.thumbsup") {
                            coordinator.triggerBilibiliInteraction("like")
                        }
                        KinoGlassButton("投币", icon: "bitcoinsign.circle") {
                            coordinator.triggerBilibiliInteraction("coin")
                        }
                        KinoGlassButton("收藏", icon: "star") {
                            coordinator.triggerBilibiliInteraction("fav")
                        }
                        KinoAmberButton("三连", icon: "sparkles") {
                            coordinator.triggerBilibiliInteraction("triple")
                        }
                    }
                }

                if !biliCtx.qualityOptions.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        KinoSectionHeader("画质")

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            ForEach(biliCtx.qualityOptions) { opt in
                                let isCurrent = opt.qn == biliCtx.activeQn
                                Button {
                                    KinoHaptics.shared.tap()
                                    coordinator.selectBilibiliQuality(qn: opt.qn, audioId: biliCtx.activeAudioId)
                                    activeDrawer = nil
                                } label: {
                                    VStack(spacing: 2) {
                                        Text(compactQualityLabel(opt.description))
                                            .font(KinoTheme.Typography.metaMedium)
                                            .foregroundStyle(isCurrent ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                            .lineLimit(1)
                                        if !opt.codecLabel.isEmpty {
                                            Text(opt.codecLabel)
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(opt.isHDR ? KinoTheme.Palette.amber : KinoTheme.Palette.textTertiary)
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 6)
                                    .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.72, highlighted: isCurrent)
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                            }
                        }
                    }
                }

                if !biliCtx.audioOptions.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        KinoSectionHeader("音质")

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                            ForEach(biliCtx.audioOptions) { audio in
                                let isCurrent = audio.qn == biliCtx.activeAudioId
                                Button {
                                    KinoHaptics.shared.tap()
                                    coordinator.selectBilibiliQuality(qn: biliCtx.activeQn, audioId: audio.qn)
                                    activeDrawer = nil
                                } label: {
                                    HStack {
                                        Text(audio.audioQualityLabel)
                                            .font(KinoTheme.Typography.metaMedium)
                                            .foregroundStyle(isCurrent ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                        Spacer()
                                        if isCurrent {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(KinoTheme.Palette.amber)
                                        }
                                    }
                                    .padding(11)
                                    .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.72, highlighted: isCurrent)
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Shared Player Chrome

private extension View {
    @ViewBuilder
    func playerChromeGlass<S: InsettableShape>(in shape: S, interactive: Bool = true) -> some View {
        self
            .kinoLiquidGlass(
                tint: nil,
                interactive: interactive,
                clear: true,
                in: shape
            )
    }
}

private struct PlayerSystemStatusCluster: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: 7) {
                Text(clockText(context.date))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())

                batteryView
            }
            .foregroundStyle(.white.opacity(0.94))
        }
        #if canImport(UIKit)
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
        }
        #endif
    }

    private func clockText(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
    }

    @ViewBuilder
    private var batteryView: some View {
        #if canImport(UIKit)
        let level = UIDevice.current.batteryLevel < 0 ? 1.0 : CGFloat(UIDevice.current.batteryLevel)
        let charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2.4)
                .strokeBorder(
                    level <= 0.2 && !charging ? Color.red.opacity(0.95) : Color.white.opacity(0.82),
                    lineWidth: 1
                )
                .frame(width: 22, height: 11)

            RoundedRectangle(cornerRadius: 1.4)
                .fill(level <= 0.2 && !charging ? Color.red : Color.white.opacity(0.90))
                .frame(width: max(2, 18 * level), height: 7)
                .padding(.leading, 2)

            RoundedRectangle(cornerRadius: 1)
                .fill(Color.white.opacity(0.72))
                .frame(width: 2, height: 5)
                .offset(x: 23)

            if charging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 7, weight: .black))
                    .foregroundStyle(Color.black)
                    .offset(x: 7)
            }
        }
        .frame(width: 26, height: 12)
        #endif
    }
}

// MARK: - Isolated 5Hz Timeline Pills

private struct PlayerTimePillView: View {
    @ObservedObject var timeline: PlayerTimelineState
    let isLive: Bool
    var compact: Bool = false
    let previewTime: TimeInterval?

    var body: some View {
        let current = previewTime ?? timeline.currentTime
        HStack(spacing: 5) {
            if isLive {
                KinoPulseDot(color: KinoTheme.Palette.liveRed, size: 5.5)
                Text("LIVE")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
            } else {
                Text("\(PlayerTimeFormatter.formatCompact(current)) / \(PlayerTimeFormatter.formatCompact(timeline.duration))")
                    .font(.system(size: compact ? 12 : 13, weight: .medium, design: .rounded).monospacedDigit())
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(.white.opacity(0.96))
        .padding(.horizontal, compact ? 11 : 14)
        .frame(height: 36)
        .playerChromeGlass(in: Capsule(style: .continuous), interactive: false)
    }
}

/// Full-width white cinema scrubber with isolated timeline observation. Dragging
/// exposes the target time to the left pill without republishing the HUD state.
private struct PlayerCinemaScrubberBar: View {
    @ObservedObject var timeline: PlayerTimelineState
    @Binding var previewTime: TimeInterval?
    let onSeekCommit: (TimeInterval) -> Void
    let onScrubInteract: () -> Void

    @State private var isDragging = false
    @State private var dragTime: TimeInterval = 0
    @State private var dragStartOrigin: TimeInterval = 0
    @State private var lastInteractPing: TimeInterval = 0

    var body: some View {
        let total = max(timeline.duration, 1)
        let active = isDragging ? dragTime : timeline.currentTime
        let playFraction = min(max(active / total, 0), 1)
        let bufferFraction = min(max(timeline.bufferedTime / total, 0), 1)
        let trackHeight: CGFloat = isDragging ? 6 : 3.5
        let thumbSize: CGFloat = isDragging ? 17 : 12

        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let thumbX = max(0, min(width - thumbSize, CGFloat(playFraction) * width - thumbSize / 2))

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.18))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color.black.opacity(0.25), lineWidth: 0.5)
                    }
                    .frame(height: trackHeight)

                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.36))
                    .frame(width: width * CGFloat(bufferFraction), height: trackHeight)

                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.86), Color.white],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(thumbSize / 2, width * CGFloat(playFraction)), height: trackHeight)
                    .shadow(color: Color.white.opacity(isDragging ? 0.35 : 0.18), radius: isDragging ? 5 : 3)

                if isDragging {
                    Circle()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 28, height: 28)
                        .offset(x: thumbX - 5)
                }

                Circle()
                    .fill(Color.white)
                    .overlay {
                        Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5)
                    }
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: Color.black.opacity(0.35), radius: 2.5, y: 1)
                    .offset(x: thumbX)
            }
            .frame(height: 32)
            .animation(.spring(response: 0.22, dampingFraction: 0.82), value: isDragging)
            .overlay(alignment: .topLeading) {
                if isDragging {
                    HStack(spacing: 6) {
                        Text(PlayerTimeFormatter.formatCompact(dragTime))
                            .foregroundStyle(.white)
                        Text(PlayerTimeFormatter.formatSignedDelta(dragTime - dragStartOrigin))
                            .foregroundStyle(Color.white.opacity(0.70))
                    }
                    .font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .playerChromeGlass(in: Capsule(style: .continuous), interactive: false)
                    .fixedSize()
                    .offset(x: max(0, min(width - 112, thumbX - 48)), y: -32)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let now = Date().timeIntervalSinceReferenceDate
                        if !isDragging {
                            dragStartOrigin = timeline.currentTime
                            dragTime = timeline.currentTime
                            isDragging = true
                            lastInteractPing = now
                            onScrubInteract()
                        } else if now - lastInteractPing > 0.55 {
                            lastInteractPing = now
                            onScrubInteract()
                        }
                        let fraction = min(max(value.location.x / width, 0), 1)
                        dragTime = Double(fraction) * timeline.duration
                        previewTime = dragTime
                    }
                    .onEnded { value in
                        let fraction = min(max(value.location.x / width, 0), 1)
                        let target = Double(fraction) * timeline.duration
                        isDragging = false
                        previewTime = nil
                        onSeekCommit(target)
                    }
            )
        }
        .frame(height: 32)
        .accessibilityElement()
        .accessibilityValue(Text("\(PlayerTimeFormatter.formatCompact(active)) / \(PlayerTimeFormatter.formatCompact(timeline.duration))"))
    }
}

private struct PlayerIntroSkipBanner: View {
    @ObservedObject var timeline: PlayerTimelineState
    let introSkipSeconds: TimeInterval
    let onSkip: () -> Void

    var body: some View {
        if timeline.currentTime < introSkipSeconds {
            HStack {
                Spacer()
                KinoAmberButton("跳过片头", icon: "forward.end.fill", action: onSkip)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }
}

/// SF Symbol "replace" morph on iOS 17+ (pause <-> play), plain swap on iOS 16.
struct KinoSymbolReplaceTransition: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.contentTransition(.symbolEffect(.replace))
        } else {
            content
        }
    }
}
