import SwiftUI

/// Minimalist Obsidian + Warm Amber player HUD with:
/// - Top glass bar (Back, Title, Telemetry toggle, Danmu toggle/config, Cast, PiP, Engine)
/// - Live Hardware/Codec/FPS/HDR floating stats card
/// - Bottom glass transport dock (scrub bar, speed, aspect ratio, tracks, episodes, screen lock, rotate)
struct PlayerHUDView: View {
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
                        colors: [Color.black.opacity(0.76), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 112)

                    Spacer()

                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.84)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 158)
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
                    .padding(.top, isHUDVisible ? 66 : 18)
                    .padding(.leading, 18)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
            }

            // Toast notification pill
            if let toast = coordinator.toastBanner {
                VStack {
                    Text(toast)
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.82, highlighted: true)
                        .padding(.top, isHUDVisible ? 64 : 20)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Center buffering spinner or error banner
            if let err = coordinator.errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(KinoTheme.Palette.amber)
                    Text("播放失败")
                        .font(KinoTheme.Typography.sectionTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text(err)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                    HStack(spacing: 10) {
                        KinoAmberButton("切换 FFmpeg 内核重试", icon: "arrow.triangle.2.circlepath") {
                            coordinator.switchEngine(.ffmpeg)
                        }
                        KinoGlassButton("关闭") {
                            onClose()
                        }
                    }
                }
                .padding(20)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.86)
            } else if coordinator.isBuffering {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(KinoTheme.Palette.amber)
                    Text("缓冲中...")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.76)
                .allowsHitTesting(false)
            }

            // Screen-lock minimal unlock button OR full HUD bars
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
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                                .frame(width: 44, height: 44)
                                .kinoGlassCard(cornerRadius: 22, tintOpacity: 0.80, highlighted: true)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                        .padding(.leading, 22)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            } else if isHUDVisible {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    // Left-edge screen lock button + optional Skip Intro pill
                    HStack {
                        Button {
                            KinoHaptics.shared.lockEngage()
                            withAnimation(KinoTheme.Motion.standard) {
                                isScreenLocked = true
                            }
                            onInteraction()
                        } label: {
                            Image(systemName: "lock.open")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .frame(width: 38, height: 38)
                                .kinoGlassCard(cornerRadius: 19, tintOpacity: 0.68)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                        Spacer()

                        if let req = coordinator.currentRequest,
                           req.introSkipSeconds > 0,
                           coordinator.currentTime < req.introSkipSeconds {
                            KinoAmberButton("跳过片头", icon: "forward.end.fill") {
                                coordinator.skipIntro()
                                onInteraction()
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 10)

                    bottomDock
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

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                KinoHaptics.shared.tap()
                onClose()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .frame(width: 38, height: 38)
                    .kinoGlassCard(cornerRadius: 19, tintOpacity: 0.68)
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

            VStack(alignment: .leading, spacing: 2) {
                Text(coordinator.currentRequest?.title ?? "Lgerkino")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(1)
                if let sub = coordinator.currentRequest?.subtitle {
                    Text(sub)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            // Live stats toggle pill
            hudIconButton(
                icon: "waveform.path.ecg",
                active: showTelemetryOverlay
            ) {
                withAnimation(KinoTheme.Motion.standard) {
                    showTelemetryOverlay.toggle()
                }
            }

            // Danmu settings drawer
            hudIconButton(
                icon: danmuEngine.settings.enabled ? "captions.bubble.fill" : "captions.bubble",
                active: danmuEngine.settings.enabled
            ) {
                activeDrawer = .danmu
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

            // More settings (Engine / Aspect / Speed)
            hudIconButton(icon: "slider.horizontal.3", active: false) {
                activeDrawer = .settings
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    // MARK: - Bottom Transport Dock

    private var bottomDock: some View {
        VStack(spacing: 10) {
            // Precision Scrubber Row
            if coordinator.currentRequest?.isLive != true {
                HStack(spacing: 10) {
                    Text(PlayerTimeFormatter.format(isDraggingScrubber ? dragScrubTime : coordinator.currentTime))
                        .font(KinoTheme.Typography.telemetry)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .frame(minWidth: 46, alignment: .leading)

                    precisionScrubber

                    Text(PlayerTimeFormatter.format(coordinator.duration))
                        .font(KinoTheme.Typography.telemetry)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .frame(minWidth: 46, alignment: .trailing)
                }
            } else {
                HStack(spacing: 8) {
                    KinoTelemetryBadge("LIVE 直播中", tone: .live, showDot: true)
                    liveDanmuStatusPill
                    Spacer()
                    KinoTelemetryBadge(coordinator.metrics.compactSummary, tone: .neutral)
                }
            }

            // Action Controls Row
            HStack(spacing: 14) {
                Button {
                    KinoHaptics.shared.tap()
                    coordinator.togglePlayPause()
                    onInteraction()
                } label: {
                    Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                if coordinator.currentRequest?.isLive != true {
                    Button {
                        KinoHaptics.shared.soft()
                        coordinator.seekBy(delta: -10)
                        onInteraction()
                    } label: {
                        Image(systemName: "gobackward.10")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                    Button {
                        KinoHaptics.shared.soft()
                        coordinator.seekBy(delta: 10)
                        onInteraction()
                    } label: {
                        Image(systemName: "goforward.10")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                } else {
                    Button {
                        KinoHaptics.shared.tap()
                        coordinator.reloadCurrentStream()
                        onInteraction()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }

                Spacer(minLength: 4)

                // Quick Danmu toggle pill
                Button {
                    KinoHaptics.shared.selection()
                    danmuEngine.settings.enabled.toggle()
                    onInteraction()
                } label: {
                    Text(danmuEngine.settings.enabled ? "弹幕 开" : "弹幕 关")
                        .font(KinoTheme.Typography.telemetry)
                        .foregroundStyle(danmuEngine.settings.enabled ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.65, highlighted: danmuEngine.settings.enabled)
                }
                .buttonStyle(.plain)

                // Speed cycle / settings
                if coordinator.currentRequest?.isLive != true {
                    Button {
                        KinoHaptics.shared.selection()
                        activeDrawer = .settings
                        onInteraction()
                    } label: {
                        Text(String(format: "%.2gx", coordinator.playbackRate))
                            .font(KinoTheme.Typography.telemetry)
                            .foregroundStyle(coordinator.playbackRate != 1.0 ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.65, highlighted: coordinator.playbackRate != 1.0)
                    }
                    .buttonStyle(.plain)
                }

                // Tracks (Audio / Subtitle)
                Button {
                    KinoHaptics.shared.selection()
                    activeDrawer = .tracks
                    onInteraction()
                } label: {
                    Text("音轨/字幕")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.65)
                }
                .buttonStyle(.plain)

                // Live CDN / Quality or IPTV multi-line picker
                if let liveLabel = coordinator.currentRequest?.liveContext?.currentQualityLabel {
                    Button {
                        KinoHaptics.shared.selection()
                        activeDrawer = .liveStream
                        onInteraction()
                    } label: {
                        Text(liveLabel)
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.65, highlighted: true)
                    }
                    .buttonStyle(.plain)
                }

                // Bilibili DASH quality / audio & quick interaction pill
                if let biliCtx = coordinator.currentRequest?.bilibiliContext {
                    Button {
                        KinoHaptics.shared.selection()
                        activeDrawer = .bilibiliStream
                        onInteraction()
                    } label: {
                        Text(biliCtx.activeQualityLabel)
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.65, highlighted: true)
                    }
                    .buttonStyle(.plain)
                }

                // Episodes button if multi-episode
                if let eps = coordinator.currentRequest?.episodes, eps.count > 1 {
                    Button {
                        KinoHaptics.shared.selection()
                        activeDrawer = .episodes
                        onInteraction()
                    } label: {
                        Text("选集")
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.65, highlighted: true)
                    }
                    .buttonStyle(.plain)
                }

                // Landscape rotate / lock
                Button {
                    KinoHaptics.shared.tap()
                    orientation.toggleLandscapeLock()
                    onInteraction()
                } label: {
                    Image(systemName: orientation.isLandscapeLocked ? "rectangle.portrait.rotate" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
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
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(active ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                .frame(width: 36, height: 36)
                .kinoGlassCard(cornerRadius: 18, tintOpacity: 0.68, highlighted: active)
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

    private var danmuSettingsSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            KinoSectionHeader("120Hz / 60Hz 弹幕控制台", badge: danmuEngine.sourceLabel)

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

            Toggle("启用弹幕层", isOn: $danmuEngine.settings.enabled)
                .tint(KinoTheme.Palette.amber)

            HStack(spacing: 10) {
                KinoAmberButton("加载压测弹幕 (420条)", icon: "sparkles") {
                    danmuEngine.loadDemoStressDanmu(duration: max(coordinator.duration, 300), count: 420)
                    coordinator.showToast("已注入 420 条测试弹幕")
                }
                KinoGlassButton("发射测试弹幕", icon: "paperplane.fill") {
                    danmuEngine.emitRealtimeBullet(
                        DanmuItem(
                            time: coordinator.currentTime,
                            type: .scroll,
                            color: "#E5A95C",
                            text: "Lgerkino 实时弹幕测试 · \(coordinator.metrics.displayMaxFPS)Hz"
                        )
                    )
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                sliderRow(title: "字号", valueLabel: "\(Int(danmuEngine.settings.fontSize)) pt") {
                    Slider(value: $danmuEngine.settings.fontSize, in: 14...36, step: 1)
                        .tint(KinoTheme.Palette.amber)
                }
                sliderRow(title: "不透明度", valueLabel: "\(Int(danmuEngine.settings.opacity * 100))%") {
                    Slider(value: $danmuEngine.settings.opacity, in: 0.2...1.0, step: 0.05)
                        .tint(KinoTheme.Palette.amber)
                }
                sliderRow(title: "滚动速度", valueLabel: String(format: "%.1fx", danmuEngine.settings.speed)) {
                    Slider(value: $danmuEngine.settings.speed, in: 0.5...2.0, step: 0.1)
                        .tint(KinoTheme.Palette.amber)
                }
                sliderRow(title: "显示区域", valueLabel: "\(Int(danmuEngine.settings.areaLimit * 100))%") {
                    Slider(value: $danmuEngine.settings.areaLimit, in: 0.25...1.0, step: 0.25)
                        .tint(KinoTheme.Palette.amber)
                }
                sliderRow(title: "时间偏移", valueLabel: String(format: "%+.1fs", danmuEngine.settings.timeOffset)) {
                    Slider(value: $danmuEngine.settings.timeOffset, in: -10...10, step: 0.5)
                        .tint(KinoTheme.Palette.amber)
                }
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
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
    private var liveDanmuStatusPill: some View {
        let st = liveDanmuService.status
        switch st.state {
        case .connected:
            KinoTelemetryBadge("实时弹幕 · \(st.count)", tone: .online, showDot: true)
        case .connecting:
            KinoTelemetryBadge("弹幕连接中…", tone: .amber, showDot: true)
        case .error:
            Button {
                KinoHaptics.shared.tap()
                Task { _ = await liveDanmuService.reconnect() }
                onInteraction()
            } label: {
                KinoTelemetryBadge("弹幕断开 · 点此重连", tone: .amber)
            }
            .buttonStyle(.plain)
        case .unsupported:
            KinoTelemetryBadge("IPTV 无弹幕", tone: .neutral)
        case .idle:
            EmptyView()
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

    private func sliderRow<Control: View>(title: String, valueLabel: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
                Text(valueLabel)
                    .font(KinoTheme.Typography.telemetry)
                    .foregroundStyle(KinoTheme.Palette.amberBright)
            }
            control()
        }
    }
}
