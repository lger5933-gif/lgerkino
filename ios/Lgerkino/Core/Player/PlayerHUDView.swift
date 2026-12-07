import SwiftUI

/// Minimalist Obsidian + Warm Amber player HUD with:
/// - Top glass bar (Back, Title, Telemetry toggle, Danmu toggle/config, Cast, PiP, Engine)
/// - Live Hardware/Codec/FPS/HDR floating stats card
/// - Bottom glass transport dock (scrub bar, speed, aspect ratio, tracks, episodes, screen lock, rotate)
struct PlayerHUDView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoGlassTheme) private var glassTheme

    @ObservedObject var coordinator: PlayerCoordinator
    @ObservedObject var danmuEngine: DanmuEngine
    @ObservedObject var castManager: CastManager
    @ObservedObject var liveDanmuService: LiveDanmuService
    @ObservedObject var orientation = OrientationManager.shared

    @Binding var isHUDVisible: Bool
    @Binding var isScreenLocked: Bool
    @Binding var showTelemetryOverlay: Bool
    let onClose: () -> Void
    let onInteraction: () -> Void

    @State private var isDraggingScrubber = false
    @State private var dragScrubTime: TimeInterval = 0
    @State private var activeDrawer: PlayerDrawer?
    @State private var newBlockWord: String = ""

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
        ZStack {
            // Subtle top/bottom vignette gradients when HUD is visible
            if isHUDVisible && !isScreenLocked {
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color.black.opacity(0.68), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 88)

                    Spacer()

                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.76)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: coordinator.currentRequest?.isLive == true ? 96 : 118)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // Live parameter telemetry card (top-left under top bar)
            if showTelemetryOverlay {
                VStack {
                    HStack {
                        telemetryFloatingCard
                        Spacer()
                    }
                    .padding(.top, isHUDVisible ? 58 : 16)
                    .padding(.leading, 16)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
            }

            // Toast notification pill
            if let toast = coordinator.toastBanner {
                VStack {
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.84, highlighted: true)
                        .padding(.top, isHUDVisible ? 56 : 18)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Center buffering spinner or smart error banner
            if let err = coordinator.errorMessage {
                let isBili = coordinator.currentRequest?.bilibiliContext != nil
                let altEngine: PlayerEnginePreference = coordinator.enginePreference == .ffmpeg ? .avPlayer : .ffmpeg
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(KinoTheme.Palette.amber)
                    Text("播放失败")
                        .font(KinoTheme.Typography.sectionTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text(err)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)

                    HStack(spacing: 8) {
                        if isBili {
                            KinoAmberButton("兼容 MP4 重试", icon: "play.circle") {
                                coordinator.retryWithBilibiliMP4Fallback()
                            }
                            KinoGlassButton("切 \(altEngine.shortLabel)", icon: "arrow.triangle.2.circlepath") {
                                coordinator.switchEngine(altEngine)
                            }
                        } else {
                            KinoAmberButton("切 \(altEngine.shortLabel) 重试", icon: "arrow.triangle.2.circlepath") {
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
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.88)
            } else if coordinator.isBuffering {
                HStack(spacing: 9) {
                    ProgressView()
                        .tint(KinoTheme.Palette.amber)
                    Text("缓冲中…")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.76)
                .allowsHitTesting(false)
            }

            // Screen-lock minimal unlock button OR full slim HUD bars
            if isScreenLocked {
                if isHUDVisible {
                    HStack {
                        Button {
                            KinoHaptics.shared.lockEngage()
                            withAnimation(KinoTheme.Motion.standard) {
                                isScreenLocked = false
                            }
                            onInteraction()
                        } label: {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                                .frame(width: 40, height: 40)
                                .kinoGlassCard(cornerRadius: 20, tintOpacity: 0.80, highlighted: true)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                        .padding(.leading, 18)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            } else if isHUDVisible {
                ZStack {
                    // Left-edge vertically centered screen lock button (never blocks webcam or bottom HUD)
                    HStack {
                        Button {
                            KinoHaptics.shared.lockEngage()
                            withAnimation(KinoTheme.Motion.standard) {
                                isScreenLocked = true
                            }
                            onInteraction()
                        } label: {
                            Image(systemName: "lock.open")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .frame(width: 34, height: 34)
                                .kinoGlassCard(cornerRadius: 17, tintOpacity: 0.62)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                        .padding(.leading, 14)

                        Spacer()
                    }

                    VStack(spacing: 0) {
                        topBar
                        Spacer()

                        if let req = coordinator.currentRequest,
                           req.introSkipSeconds > 0,
                           coordinator.currentTime < req.introSkipSeconds {
                            HStack {
                                Spacer()
                                KinoAmberButton("跳过片头", icon: "forward.end.fill") {
                                    coordinator.skipIntro()
                                    onInteraction()
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                        }

                        bottomDock
                    }
                }
                .transition(.opacity)
            }
        }
        .sheet(item: $activeDrawer) { drawer in
            drawerContent(for: drawer)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Minimal Floating Glass Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                KinoHaptics.shared.tap()
                onClose()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .frame(width: 36, height: 36)
                    .kinoGlassCard(cornerRadius: 18, tintOpacity: 0.56)
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

            VStack(alignment: .leading, spacing: 1.5) {
                Text(coordinator.currentRequest?.title ?? "Lgerkino")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(1)

                if let sub = coordinator.currentRequest?.subtitle, !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            // 1-Tap Follow button when watching an Angel Live streamer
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
                    coordinator.showToast(nowFollowed ? "已关注 \(anchorName)" : "已取消关注")
                    onInteraction()
                } label: {
                    Image(systemName: followed ? "heart.fill" : "heart")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(followed ? KinoTheme.Palette.liveRed : KinoTheme.Palette.textPrimary)
                        .frame(width: 36, height: 36)
                        .kinoGlassCard(cornerRadius: 18, tintOpacity: 0.56, highlighted: followed)
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            }

            // Cast (AirPlay + DLNA)
            hudIconButton(
                icon: "airplayvideo",
                active: castManager.activeDevice != nil
            ) {
                castManager.startDiscovery()
                activeDrawer = .cast
            }

            // Picture in Picture
            if coordinator.isPiPPossible {
                hudIconButton(
                    icon: coordinator.isPiPActive ? "pip.exit" : "pip.enter",
                    active: coordinator.isPiPActive
                ) {
                    coordinator.togglePiP()
                }
            }

            // Settings (Speed / Aspect / Engine)
            hudIconButton(icon: "slider.horizontal.3", active: false) {
                activeDrawer = .settings
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    // MARK: - Refined Floating Glass Bottom Transport Dock

    private var bottomDock: some View {
        let isLive = coordinator.currentRequest?.isLive == true
        let isTranslucent = glassTheme == .translucent
        let dockRadius: CGFloat = isLive ? 26 : 24

        return VStack(spacing: isLive ? 0 : 10) {
            if !isLive {
                HStack(spacing: 10) {
                    Text(PlayerTimeFormatter.format(isDraggingScrubber ? dragScrubTime : coordinator.currentTime))
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .frame(minWidth: 42, alignment: .leading)

                    precisionScrubber

                    Text(PlayerTimeFormatter.format(coordinator.duration))
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .frame(minWidth: 42, alignment: .trailing)
                }
            }

            HStack(spacing: 10) {
                // Primary Transport Cluster (Left)
                HStack(spacing: 6) {
                    Button {
                        KinoHaptics.shared.tap()
                        coordinator.togglePlayPause()
                        onInteraction()
                    } label: {
                        Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                            .frame(width: 36, height: 34)
                            .background(
                                KinoTheme.Palette.amber.opacity(0.14),
                                in: Circle()
                            )
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                    if !isLive {
                        Button {
                            KinoHaptics.shared.soft()
                            coordinator.seekBy(delta: -10)
                            onInteraction()
                        } label: {
                            Image(systemName: "gobackward.10")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(KinoTheme.Palette.textPrimary.opacity(0.92))
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                        Button {
                            KinoHaptics.shared.soft()
                            coordinator.seekBy(delta: 10)
                            onInteraction()
                        } label: {
                            Image(systemName: "goforward.10")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(KinoTheme.Palette.textPrimary.opacity(0.92))
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                    } else {
                        Button {
                            KinoHaptics.shared.tap()
                            coordinator.reloadCurrentStream()
                            onInteraction()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(KinoTheme.Palette.textPrimary.opacity(0.92))
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                        HStack(spacing: 5) {
                            Circle()
                                .fill(KinoTheme.Palette.liveRed)
                                .frame(width: 6, height: 6)
                            Text("LIVE")
                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(KinoTheme.Palette.liveRed.opacity(0.20), in: Capsule(style: .continuous))
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }

                Spacer(minLength: 4)

                // Essential Controls Cluster (Right)
                HStack(spacing: 7) {
                    // Danmu quick toggle / settings
                    Button {
                        KinoHaptics.shared.selection()
                        activeDrawer = .danmu
                        onInteraction()
                    } label: {
                        Image(systemName: danmuEngine.settings.enabled ? "captions.bubble.fill" : "captions.bubble")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(danmuEngine.settings.enabled ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                            .frame(width: 34, height: 32)
                            .background(
                                danmuEngine.settings.enabled ? KinoTheme.Palette.amberGlow : Color.white.opacity(0.07),
                                in: Capsule(style: .continuous)
                            )
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))

                    if !isLive {
                        hudCapsulePill(
                            title: String(format: "%.2gx", coordinator.playbackRate),
                            highlighted: abs(coordinator.playbackRate - 1.0) > 0.01
                        ) {
                            activeDrawer = .settings
                        }
                    }

                    if let liveLabel = coordinator.currentRequest?.liveContext?.currentQualityLabel {
                        hudCapsulePill(title: liveLabel, highlighted: true) {
                            activeDrawer = .liveStream
                        }
                    }

                    if let biliCtx = coordinator.currentRequest?.bilibiliContext {
                        hudCapsulePill(title: biliCtx.activeQualityLabel, highlighted: true) {
                            activeDrawer = .bilibiliStream
                        }
                    }

                    if let eps = coordinator.currentRequest?.episodes, eps.count > 1 {
                        hudCapsulePill(title: "选集", highlighted: false) {
                            activeDrawer = .episodes
                        }
                    }

                    if !coordinator.audioTracks.isEmpty || !coordinator.subtitleTracks.isEmpty {
                        hudCapsulePill(title: "音轨", highlighted: false) {
                            activeDrawer = .tracks
                        }
                    }

                    // Aspect cycle icon
                    Button {
                        KinoHaptics.shared.selection()
                        coordinator.cycleAspectMode()
                        onInteraction()
                    } label: {
                        Image(systemName: "aspectratio")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(coordinator.aspectMode != .fit ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary.opacity(0.9))
                            .frame(width: 32, height: 32)
                            .background(
                                coordinator.aspectMode != .fit ? KinoTheme.Palette.amberGlow : Color.white.opacity(0.07),
                                in: Circle()
                            )
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))

                    // Orientation lock / fullscreen
                    Button {
                        KinoHaptics.shared.tap()
                        orientation.toggleLandscapeLock()
                        onInteraction()
                    } label: {
                        Image(systemName: orientation.isLandscapeLocked ? "rectangle.portrait.rotate" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textPrimary.opacity(0.92))
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.07), in: Circle())
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, isLive ? 10 : 12)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: dockRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: dockRadius, style: .continuous)
                    .fill(
                        isTranslucent
                            ? Color.white.opacity(0.10)
                            : Color(hex: 0x090C12).opacity(0.54)
                    )
                RoundedRectangle(cornerRadius: dockRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isTranslucent ? 0.16 : 0.08),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                RoundedRectangle(cornerRadius: dockRadius, style: .continuous)
                    .strokeBorder(KinoTheme.Palette.glassRim(for: glassTheme), lineWidth: isTranslucent ? 0.8 : 0.65)
            }
            .shadow(color: Color.black.opacity(0.42), radius: 22, x: 0, y: 10)
        }
        .frame(maxWidth: horizontalSizeClass == .regular ? 740 : .infinity)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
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
            .foregroundStyle(highlighted ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary.opacity(0.9))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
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
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var liveDanmuCompactPill: some View {
        let st = liveDanmuService.status
        switch st.state {
        case .connected:
            Button {
                KinoHaptics.shared.selection()
                activeDrawer = .danmu
                onInteraction()
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(KinoTheme.Palette.onlineGreen)
                        .frame(width: 5, height: 5)
                    Text("\(st.count)")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(KinoTheme.Palette.onlineGreen)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(KinoTheme.Palette.onlineGreen.opacity(0.14), in: Capsule(style: .continuous))
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.plain)
        case .connecting:
            Text("连弹幕…")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(KinoTheme.Palette.amberBright)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(KinoTheme.Palette.amberGlow, in: Capsule(style: .continuous))
                .fixedSize(horizontal: true, vertical: false)
        case .error:
            Button {
                KinoHaptics.shared.tap()
                Task { _ = await liveDanmuService.reconnect() }
                onInteraction()
            } label: {
                Text("重连弹幕")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(KinoTheme.Palette.amberGlow, in: Capsule(style: .continuous))
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.plain)
        default:
            EmptyView()
        }
    }

    // MARK: - Precision Warm Amber Scrubber

    private var precisionScrubber: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let total = max(coordinator.duration, 1)
            let activeTime = isDraggingScrubber ? dragScrubTime : coordinator.currentTime
            let playFraction = CGFloat(min(max(activeTime / total, 0), 1))
            let bufferFraction = CGFloat(min(max(coordinator.bufferedTime / total, 0), 1))

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.16))
                    .frame(height: isDraggingScrubber ? 5.5 : 3.5)

                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.32))
                    .frame(width: width * bufferFraction, height: isDraggingScrubber ? 5.5 : 3.5)

                Capsule(style: .continuous)
                    .fill(KinoTheme.Palette.amberButtonGradient)
                    .frame(width: max(4, width * playFraction), height: isDraggingScrubber ? 5.5 : 3.5)
                    .shadow(color: KinoTheme.Palette.amber.opacity(0.55), radius: 5)

                Circle()
                    .fill(KinoTheme.Palette.amberBright)
                    .frame(width: isDraggingScrubber ? 16 : 11, height: isDraggingScrubber ? 16 : 11)
                    .shadow(color: KinoTheme.Palette.amber.opacity(0.8), radius: 6)
                    .offset(x: max(0, min(width - 14, width * playFraction - 7)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isDraggingScrubber = true
                        let pct = min(max(value.location.x / width, 0), 1)
                        dragScrubTime = Double(pct) * coordinator.duration
                        onInteraction()
                    }
                    .onEnded { value in
                        let pct = min(max(value.location.x / width, 0), 1)
                        let target = Double(pct) * coordinator.duration
                        isDraggingScrubber = false
                        coordinator.seek(to: target, autoPlay: coordinator.isPlaying)
                        KinoHaptics.shared.soft()
                        onInteraction()
                    }
            )
        }
        .frame(height: 26)
    }

    // MARK: - Live Telemetry Floating Panel

    private var telemetryFloatingCard: some View {
        let m = coordinator.metrics
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(KinoTheme.Palette.onlineGreen)
                    .frame(width: 5.5, height: 5.5)
                Text("LIVE TELEMETRY")
                    .font(KinoTheme.Typography.micro)
                    .tracking(0.8)
                    .foregroundStyle(KinoTheme.Palette.amberBright)
            }
            telemetryLine("内核", "\(m.engineName) · \(m.hwDecodeLabel)")
            telemetryLine("画面", "\(m.resolution) · \(m.hdrTag) · \(m.videoCodec)")
            telemetryLine("帧率", String(format: "片源 %.1f FPS / 屏幕 %dHz", m.sourceFPS, m.displayMaxFPS))
            telemetryLine("缓冲/码率", String(format: "%.1fs · %d kbps · 丢帧 %d", m.bufferDuration, m.bitrateKbps, m.droppedFrames))
            telemetryLine("弹幕引擎", "活跃 \(danmuEngine.activeBulletCount) 条 · 限流 \(danmuEngine.droppedForBackpressureCount)")
        }
        .padding(12)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78)
    }

    private func telemetryLine(_ key: String, _ val: String) -> some View {
        HStack(spacing: 8) {
            Text(key)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .frame(width: 54, alignment: .leading)
            Text(val)
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(KinoTheme.Palette.textPrimary)
        }
    }

    private func hudIconButton(icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
            onInteraction()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(active ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                .frame(width: 33, height: 33)
                .kinoGlassCard(cornerRadius: 16.5, tintOpacity: 0.62, highlighted: active)
        }
        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
    }

    // MARK: - Sheet Drawers (Danmu / Tracks / Cast / Settings / Episodes)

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

    // MARK: - Pro Danmaku Studio Drawer

    private var danmuSettingsSheet: some View {
        let isLive = coordinator.currentRequest?.isLive == true
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                KinoSectionHeader("专业弹幕控制台", badge: "\(danmuEngine.activeBulletCount) 活跃")
                Button {
                    KinoHaptics.shared.selection()
                    let servers = danmuEngine.settings.servers
                    let words = danmuEngine.settings.blockWords
                    var reset = DanmuSettings.default
                    reset.servers = servers
                    reset.blockWords = words
                    danmuEngine.settings = reset
                    coordinator.showToast("已重置弹幕样式为默认")
                } label: {
                    Text("恢复默认")
                        .font(KinoTheme.Typography.micro)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(KinoTheme.Palette.surfaceElevated, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            // Live interactive preview canvas reflecting real-time settings
            danmuLivePreviewCard

            // Live WebSocket connection health (shown only for live streams)
            if liveDanmuService.status.state != .idle {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(liveDanmuService.status.label)
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        if let err = liveDanmuService.status.error, !err.isEmpty {
                            Text(err)
                                .font(KinoTheme.Typography.micro)
                                .foregroundStyle(KinoTheme.Palette.amber)
                                .lineLimit(2)
                        } else if liveDanmuService.status.count > 0 {
                            Text("本场已接收 \(liveDanmuService.status.count) 条实时弹幕")
                                .font(KinoTheme.Typography.micro.monospacedDigit())
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }
                    }
                    Spacer()
                    if liveDanmuService.status.state != .unsupported {
                        KinoGlassButton("重连", icon: "arrow.clockwise") {
                            Task { _ = await liveDanmuService.reconnect() }
                        }
                    }
                }
                .padding(12)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
            }

            // Master switch + One-Tap Scene Presets
            VStack(alignment: .leading, spacing: 10) {
                Toggle("启用弹幕显示", isOn: $danmuEngine.settings.enabled)
                    .tint(KinoTheme.Palette.amber)

                Text("场景预设（一键套用）")
                    .font(KinoTheme.Typography.micro)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)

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

            // Display Region & Area Controls
            VStack(alignment: .leading, spacing: 11) {
                Text("显示区域与位置")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)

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
                        ForEach([(0.25, "1/4 屏"), (0.5, "半屏"), (0.75, "3/4 屏"), (1.0, "全屏")], id: \.0) { pair in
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

            // Type & Style Filter Toggles
            VStack(alignment: .leading, spacing: 10) {
                Text("弹幕类型与视觉过滤")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    danmuToggleChip("滚动弹幕", isOn: $danmuEngine.settings.allowScroll)
                    danmuToggleChip("顶部弹幕", isOn: $danmuEngine.settings.allowTop)
                    danmuToggleChip("底部弹幕", isOn: $danmuEngine.settings.allowBottom)
                    danmuToggleChip("彩色弹幕", isOn: $danmuEngine.settings.allowColorful)
                    danmuToggleChip("字体加粗", isOn: $danmuEngine.settings.fontWeightBold)
                    danmuToggleChip("智能防重叠", isOn: $danmuEngine.settings.antiOverlap)
                }
            }
            .padding(13)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)

            // Precision Parameter Sliders with fine +/- stepping
            VStack(alignment: .leading, spacing: 13) {
                steppedSliderRow(title: "字号大小", valueLabel: "\(Int(danmuEngine.settings.fontSize)) pt", value: $danmuEngine.settings.fontSize, range: 12...36, step: 1)
                steppedSliderRow(title: "不透明度", valueLabel: "\(Int(danmuEngine.settings.opacity * 100))%", value: $danmuEngine.settings.opacity, range: 0.15...1.0, step: 0.05)
                steppedSliderRow(title: "滚动速度", valueLabel: String(format: "%.1fx", danmuEngine.settings.speed), value: $danmuEngine.settings.speed, range: 0.4...2.2, step: 0.1)
                steppedSliderRow(title: "同屏密度", valueLabel: "\(Int(danmuEngine.settings.density * 100))%", value: $danmuEngine.settings.density, range: 0.2...1.0, step: 0.05)
                steppedSliderRow(title: "轨道行距", valueLabel: "\(Int(danmuEngine.settings.lineSpacing)) pt", value: $danmuEngine.settings.lineSpacing, range: 2...24, step: 1)
                steppedSliderRow(title: "描边清晰度", valueLabel: String(format: "%.1f pt", danmuEngine.settings.strokeWidth), value: $danmuEngine.settings.strokeWidth, range: 0...3.0, step: 0.3)

                if !isLive {
                    steppedSliderRow(title: "时间轴偏移", valueLabel: String(format: "%+.1fs", danmuEngine.settings.timeOffset), value: $danmuEngine.settings.timeOffset, range: -15...15, step: 0.5)
                }
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)

            // Quick In-Player Keyword Filter
            VStack(alignment: .leading, spacing: 10) {
                Text("屏蔽词")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)

                HStack(spacing: 8) {
                    TextField("输入要屏蔽的词…", text: $newBlockWord)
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

                // Active region highlight band
                Rectangle()
                    .fill(KinoTheme.Palette.amber.opacity(0.08))
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(KinoTheme.Palette.amber.opacity(0.35)).frame(height: 0.8)
                    }
                    .frame(width: geo.size.width, height: bandH)
                    .offset(y: bandOffsetY)

                VStack(alignment: .leading, spacing: max(2, s.lineSpacing * 0.45)) {
                    Text("实时预览 · 描边清晰不漂移")
                        .font(previewFont)
                        .foregroundStyle(Color.white)
                    Text("前方高能名场面 666666")
                        .font(previewFont)
                        .foregroundStyle(s.allowColorful ? KinoTheme.Palette.amberBright : Color.white)
                        .padding(.leading, 48)
                    if activeFraction >= 0.45 {
                        Text("这画质配曜石黑太高级了")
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
        .frame(height: 82)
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
        .buttonStyle(.plain)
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
        .buttonStyle(.plain)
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
        coordinator.showToast("已应用弹幕场景预设")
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
                            .frame(width: 22, height: 22)
                            .background(KinoTheme.Palette.surfaceElevated, in: Circle())
                    }
                    .buttonStyle(.plain)

                    Text(valueLabel)
                        .font(KinoTheme.Typography.telemetry)
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                        .frame(minWidth: 48, alignment: .center)

                    Button {
                        KinoHaptics.shared.soft()
                        value.wrappedValue = min(range.upperBound, ((value.wrappedValue + step) / step).rounded() * step)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .frame(width: 22, height: 22)
                            .background(KinoTheme.Palette.surfaceElevated, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Slider(value: value, in: range, step: step)
                .tint(KinoTheme.Palette.amber)
        }
    }

    private var tracksSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            KinoSectionHeader("内封音轨", badge: "\(coordinator.audioTracks.count)")
            if coordinator.audioTracks.isEmpty {
                Text("当前流未暴露独立可选音轨")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            } else {
                ForEach(coordinator.audioTracks) { track in
                    trackOptionRow(track)
                }
            }

            KinoSectionHeader("内封字幕", badge: "\(coordinator.subtitleTracks.count)", actionTitle: "关闭字幕") {
                coordinator.disableSubtitles()
            }
            if coordinator.subtitleTracks.isEmpty {
                Text("当前流未包含内封字幕轨")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            } else {
                ForEach(coordinator.subtitleTracks) { track in
                    trackOptionRow(track)
                }
            }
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
        .buttonStyle(.plain)
    }

    private var castSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            KinoSectionHeader("AirPlay 隔空播放")
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("系统原生 AirPlay 路由")
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text("点击右侧图标选择 Apple TV / HomePod / 支持 AirPlay 2 的电视")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                Spacer()
                #if canImport(UIKit)
                AirPlayRoutePickerButton()
                    .frame(width: 40, height: 40)
                #endif
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)

            KinoSectionHeader("局域网 DLNA 投屏", badge: castManager.isScanning ? "扫描中" : "\(castManager.discoveredDevices.count) 台", actionTitle: "重新扫描") {
                castManager.startDiscovery()
            }

            if let msg = castManager.statusMessage {
                Text(msg)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }

            if let active = castManager.activeDevice {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        KinoTelemetryBadge("正在投屏：\(active.friendlyName)", tone: .online, showDot: true)
                        Spacer()
                    }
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
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.friendlyName)
                                .font(KinoTheme.Typography.cardTitle)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                            Text(device.manufacturer)
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "paperplane.circle.fill")
                            .foregroundStyle(KinoTheme.Palette.amber)
                    }
                    .padding(12)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.68)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var playbackSettingsSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            KinoSectionHeader("播放倍速")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(speedPresets, id: \.self) { rate in
                    let active = abs(coordinator.playbackRate - rate) < 0.01
                    Button {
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
                    .buttonStyle(.plain)
                }
            }

            KinoSectionHeader("画面比例与裁切")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(VideoAspectMode.allCases) { mode in
                    let active = coordinator.aspectMode == mode
                    Button {
                        coordinator.setAspectMode(mode)
                    } label: {
                        Text(mode.rawValue)
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(active ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.72, highlighted: active)
                    }
                    .buttonStyle(.plain)
                }
            }

            KinoSectionHeader("播放内核切换", badge: coordinator.enginePreference.shortLabel)
            VStack(spacing: 8) {
                ForEach(PlayerEnginePreference.allCases) { engine in
                    let active = coordinator.enginePreference == engine
                    Button {
                        coordinator.switchEngine(engine)
                    } label: {
                        HStack {
                            Text(engine.rawValue)
                                .font(KinoTheme.Typography.cardTitle)
                                .foregroundStyle(active ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                            Spacer()
                            if active {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(KinoTheme.Palette.amber)
                            }
                        }
                        .padding(12)
                        .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.70, highlighted: active)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var episodesSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            let episodes = coordinator.currentRequest?.episodes ?? []
            let activeIdx = coordinator.currentRequest?.currentEpisodeIndex ?? 0
            KinoSectionHeader("选集", badge: "共 \(episodes.count) 集")

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Array(episodes.enumerated()), id: \.element.id) { idx, ep in
                    let isCurrent = idx == activeIdx
                    Button {
                        coordinator.selectEpisode(at: idx)
                        activeDrawer = nil
                    } label: {
                        Text(ep.title)
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(isCurrent ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 8)
                            .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.72, highlighted: isCurrent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var liveStreamPickerSheet: some View {
        if let liveCtx = coordinator.currentRequest?.liveContext {
            switch liveCtx {
            case .iptv(_, _, _, let channelName, _, let lines, let activeIdx, _):
                VStack(alignment: .leading, spacing: 12) {
                    KinoSectionHeader("\(channelName) · 切换线路", badge: "\(lines.count) 条线路")
                    ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                        let isCurrent = idx == activeIdx
                        let title = (line.label?.isEmpty == false) ? line.label! : "线路 \(idx + 1)"
                        Button {
                            coordinator.switchIPTVLine(to: idx)
                            activeDrawer = nil
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(title)
                                        .font(KinoTheme.Typography.cardTitle)
                                        .foregroundStyle(isCurrent ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                    Text(URL(string: line.url)?.host ?? line.url)
                                        .font(KinoTheme.Typography.micro)
                                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if isCurrent {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(KinoTheme.Palette.amber)
                                }
                            }
                            .padding(12)
                            .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.72, highlighted: isCurrent)
                        }
                        .buttonStyle(.plain)
                    }
                }

            case .angelLive(_, _, let platformName, _, _, _, let routes, let activeRIdx, let activeQIdx):
                VStack(alignment: .leading, spacing: 16) {
                    KinoSectionHeader("\(platformName) · 线路与画质", badge: "\(routes.count) 条 CDN")

                    ForEach(Array(routes.enumerated()), id: \.offset) { rIdx, route in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(route.displayName)
                                .font(KinoTheme.Typography.metaMedium)
                                .foregroundStyle(rIdx == activeRIdx ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)

                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                                ForEach(Array(route.qualitys.enumerated()), id: \.offset) { qIdx, quality in
                                    let isCurrent = rIdx == activeRIdx && qIdx == activeQIdx
                                    Button {
                                        coordinator.selectAngelLiveQuality(routeIndex: rIdx, qualityIndex: qIdx)
                                        activeDrawer = nil
                                    } label: {
                                        VStack(spacing: 3) {
                                            Text(quality.title)
                                                .font(KinoTheme.Typography.metaMedium)
                                                .foregroundStyle(isCurrent ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                                .lineLimit(1)
                                            if let codec = quality.liveCodeType, !codec.isEmpty {
                                                Text(codec.uppercased())
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                                            }
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .padding(.horizontal, 6)
                                        .kinoGlassCard(cornerRadius: 10, tintOpacity: 0.72, highlighted: isCurrent)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var bilibiliStreamPickerSheet: some View {
        if let biliCtx = coordinator.currentRequest?.bilibiliContext {
            VStack(alignment: .leading, spacing: 18) {
                KinoSectionHeader("Bilibili 画质与互动", badge: biliCtx.bvid.isEmpty ? "番剧 DASH" : biliCtx.bvid)

                // Restrained Like / Coin / Favorite / Triple Combo inside Player HUD
                if !biliCtx.bvid.isEmpty {
                    HStack(spacing: 10) {
                        KinoGlassButton("点赞", icon: "hand.thumbsup") {
                            coordinator.triggerBilibiliInteraction("like")
                        }
                        KinoGlassButton("投币", icon: "bitcoinsign.circle") {
                            coordinator.triggerBilibiliInteraction("coin")
                        }
                        KinoGlassButton("收藏", icon: "star") {
                            coordinator.triggerBilibiliInteraction("fav")
                        }
                        KinoAmberButton("一键三连", icon: "sparkles") {
                            coordinator.triggerBilibiliInteraction("triple")
                        }
                    }
                }

                if !biliCtx.qualityOptions.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("视频画质 (DASH)")
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            ForEach(biliCtx.qualityOptions) { opt in
                                let isCurrent = opt.qn == biliCtx.activeQn
                                Button {
                                    coordinator.selectBilibiliQuality(qn: opt.qn, audioId: biliCtx.activeAudioId)
                                    activeDrawer = nil
                                } label: {
                                    VStack(spacing: 3) {
                                        Text(opt.description)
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
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if !biliCtx.audioOptions.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("音频轨 (Hi-Res / 杜比 / AAC)")
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                            ForEach(biliCtx.audioOptions) { audio in
                                let isCurrent = audio.qn == biliCtx.activeAudioId
                                Button {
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
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }
}
