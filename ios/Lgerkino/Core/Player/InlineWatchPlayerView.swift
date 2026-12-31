import AVFoundation
import AVKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Inline 16:9 Watch Player Controller (Shared Session Ready)

@MainActor
public final class InlineWatchSession: ObservableObject {
    @Published public var player: AVPlayer?
    @Published public var isPlaying: Bool = false
    @Published public var isBuffering: Bool = false
    @Published public var currentTime: TimeInterval = 0
    @Published public var duration: TimeInterval = 0
    @Published public var playbackRate: Float = 1.0
    @Published public var isDanmuEnabled: Bool = true
    @Published public var recoveryState: PlaybackDropRecoveryState = .idle
    @Published public var errorMessage: String?

    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var activeURL: URL?

    private(set) var cid: Int64 = 0
    private(set) var subtitleKeys: (show: String, media: String)?
    private var wantsPlayback = false
    private var resumeKey: String?
    private var resumeReady = false
    private var lastSavedPosition: TimeInterval = 0

    private func checkpoint(force: Bool) {
        guard let key = resumeKey, resumeReady, currentTime > 1,
              force || abs(lastSavedPosition - currentTime) >= 5 else { return }
        PlaybackResumeStore.shared.save(key: key, position: currentTime, duration: duration, force: force)
        lastSavedPosition = currentTime
    }
    public init() {}

    public func load(
        url: URL,
        headers: [String: String] = [:],
        startPosition: TimeInterval = 0,
        autoPlay: Bool = true,
        aid: Int64 = 0,
        cid: Int64 = 0
    ) {
        let keys = aid > 0 && cid > 0 ? SubtitleQueryBuilder.bilibiliKeys(aid: aid, cid: cid) : nil
        if let keys {
            ExternalSubtitleManager.shared.bind(mediaKey: keys.media, showKey: keys.show)
            SubtitleSmartMatcher.shared.bind(mediaKey: keys.media)
        }
        if activeURL == url && self.cid == cid && subtitleKeys?.media == keys?.media && player != nil && errorMessage == nil {
            if startPosition > 0 { seek(to: startPosition) }
            if autoPlay { play() } else { pause() }
            return
        }

        teardown()
        self.cid = cid
        subtitleKeys = keys
        if aid > 0 && cid > 0 {
            resumeKey = PlaybackResumeStore.bilibiliKey(aid: aid, cid: cid)
        }
        let resume = startPosition > 0 ? startPosition : (resumeKey.flatMap {
            PlaybackResumeStore.shared.position(for: $0)
        } ?? 0)
        wantsPlayback = autoPlay
        activeURL = url
        isBuffering = true
        errorMessage = nil

        var options: [String: Any] = [:]
        if !headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 15.0
        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling = true

        self.player = avPlayer
        timeControlObservation = avPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self, weak avPlayer] _, _ in
            Task { @MainActor [weak self, weak avPlayer] in
                guard let self, let avPlayer, self.player === avPlayer else { return }
                switch avPlayer.timeControlStatus {
                case .waitingToPlayAtSpecifiedRate:
                    self.isBuffering = true
                case .playing:
                    self.isBuffering = false
                    self.isPlaying = true
                case .paused:
                    self.isBuffering = false
                    self.isPlaying = false
                @unknown default:
                    break
                }
            }
        }

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self, weak avPlayer] observed, _ in
            Task { @MainActor [weak self, weak avPlayer] in
                guard let self, let avPlayer, self.player === avPlayer else { return }
                switch observed.status {
                case .readyToPlay:
                    self.isBuffering = false
                    let dur = observed.duration.seconds
                    if dur.isFinite && dur > 0 { self.duration = dur }
                    if resume.isFinite && resume > 1 && (self.duration <= 0 || resume < self.duration) {
                        let target = CMTime(seconds: resume, preferredTimescale: 600)
                        let reached = await avPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                        guard self.player === avPlayer else { return }
                        if reached { self.currentTime = resume }
                    }
                    guard self.player === avPlayer else { return }
                    self.resumeReady = true
                    if self.wantsPlayback {
                        avPlayer.rate = self.playbackRate
                        self.isPlaying = true
                    }
                case .failed:
                    self.isBuffering = false
                    self.isPlaying = false
                    self.errorMessage = observed.error?.localizedDescription ?? "内嵌播放失败"
                default:
                    break
                }
            }
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak avPlayer] cmTime in
            MainActor.assumeIsolated {
                guard let self, let avPlayer, self.player === avPlayer else { return }
                let sec = cmTime.seconds
                if sec.isFinite && sec >= 0 && sec != self.currentTime { self.currentTime = sec }
                if let dur = avPlayer.currentItem?.duration.seconds, dur.isFinite, dur > 0, dur != self.duration {
                    self.duration = dur
                }
                let playing = avPlayer.rate > 0.01
                if self.isPlaying != playing { self.isPlaying = playing }
                self.checkpoint(force: false)
            }
        }

    }

    public func play() {
        guard player != nil, errorMessage == nil else { return }
        wantsPlayback = true
        if duration > 0 && currentTime >= duration - 0.05 { seek(to: 0) }
        player?.rate = playbackRate
        isPlaying = true
    }

    public func pause() {
        checkpoint(force: true)
        wantsPlayback = false
        player?.pause()
        isPlaying = false
    }

    public func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    public func seek(to seconds: TimeInterval) {
        guard seconds.isFinite, player != nil else { return }
        let clamped = duration > 0 ? max(0, min(seconds, duration)) : max(0, seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player?.currentItem?.cancelPendingSeeks()
        player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
    }

    public func skip(by delta: TimeInterval) {
        seek(to: currentTime + delta)
    }

    public func cyclePlaybackRate() {
        let steps: [Float] = [1.0, 1.25, 1.5, 2.0, 0.75]
        if let idx = steps.firstIndex(where: { abs($0 - playbackRate) < 0.05 }) {
            playbackRate = steps[(idx + 1) % steps.count]
        } else {
            playbackRate = 1.0
        }
        if isPlaying {
            player?.rate = playbackRate
        }
    }

    func saveProgress() { checkpoint(force: true) }

    public func teardown() {
        checkpoint(force: true)
        resumeKey = nil
        resumeReady = false
        lastSavedPosition = 0
        if let token = timeObserverToken, let p = player {
            p.removeTimeObserver(token)
        }
        timeObserverToken = nil
        statusObservation?.invalidate()
        statusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let item = player?.currentItem {
            item.cancelPendingSeeks()
            (item.asset as? AVURLAsset)?.cancelLoading()
        }
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isPlaying = false
        isBuffering = false
        activeURL = nil
        wantsPlayback = false
        currentTime = 0
        duration = 0
        cid = 0
        errorMessage = nil
        recoveryState = .idle
    }
}

// MARK: - AVPlayerLayer UIViewRepresentable (Zero Chrome)

#if canImport(UIKit)
@MainActor
private final class InlinePiP: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    private var controller: AVPictureInPictureController?
    @Published var active = false
    @Published var failure: String?

    func bind(_ layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        controller = AVPictureInPictureController(playerLayer: layer)
        controller?.delegate = self
    }

    func toggle() {
        if active { controller?.stopPictureInPicture(); return }
        guard let controller, controller.isPictureInPicturePossible else {
            failure = "当前视频无法进入画中画，请在开始播放后重试。"
            return
        }
        controller.startPictureInPicture()
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in self.active = true }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in self.active = false }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in self.failure = error.localizedDescription }
    }
}

private struct InlineAVPlayerSurface: UIViewRepresentable {
    let pip: InlinePiP
    let player: AVPlayer?

    func makeUIView(context: Context) -> PlayerLayerHostView {
        let v = PlayerLayerHostView()
        v.backgroundColor = .black
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.player = player
        pip.bind(v.playerLayer)
        return v
    }

    func updateUIView(_ uiView: PlayerLayerHostView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerLayerHostView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
#endif

// MARK: - Yingxia Screenshot 1 Inline 16:9 Watch Player View

/// Top-pinned 16:9 inline live player with Screenshot 1's Liquid Glass HUD:
/// - Top-left: circular Liquid Glass `<` back button
/// - Top-right: 5-in-1 unified Liquid Glass capsule `[AirPlay | PiP | Danmu | Subtitles | Settings]`
/// - Center: 3 circular Liquid Glass transport buttons `[↺10] [▶/⏸] [↻10]`
/// - Bottom: time pill + scrub bar + speed pill + `⤢` seamless fullscreen button
struct InlineWatchPlayerView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var container: AppContainer
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var pip = InlinePiP()
    @StateObject private var danmu = DanmuEngine()
    @StateObject private var enhancer = VideoEnhancementController()
    @ObservedObject var session: InlineWatchSession
    @ObservedObject var subtitleManager: ExternalSubtitleManager = .shared
    @Environment(\.kinoAccentPalette) private var accentPalette

    let posterURL: String
    let title: String
    let onBack: () -> Void
    let onExpandFullscreen: (TimeInterval) -> Void
    var onOpenSubtitlePicker: (() -> Void)? = nil
    var onRetry: () -> Void

    @State private var showHUD: Bool = true
    @State private var isScrubbing: Bool = false
    @State private var scrubPreview = PlayerScrubPreview()
    @State private var hudHideTask: Task<Void, Never>?

    var body: some View {
        inlineBody
            // Video chrome stays dark in every app theme.
            .environment(\.colorScheme, .dark)
    }

    private var isRecovering: Bool {
        if case .recovering = session.recoveryState { return true }
        return false
    }

    @ViewBuilder
    private var inlineBody: some View {
        ZStack {
            Color.black

            if let player = session.player {
                #if canImport(UIKit)
                InlineAVPlayerSurface(pip: pip, player: player)
                VideoEnhancementSurfaceView(controller: enhancer, aspectMode: .fit)
                    .allowsHitTesting(false)
                    .onAppear {
                        enhancer.updateConfig(container.videoEnhancementConfig)
                        enhancer.attach(player: player)
                    }
                    .onChange(of: player) { enhancer.attach(player: $0) }
                    .onChange(of: container.videoEnhancementConfig) { enhancer.updateConfig($0) }
                    .onDisappear { enhancer.detach() }
                if session.isDanmuEnabled && !pip.active {
                    DanmuRendererView(engine: danmu, isPlaying: session.isPlaying && !session.isBuffering,
                                      playbackRate: session.playbackRate,
                                      timeProvider: { [weak player] in player?.currentTime().seconds ?? 0 })
                        .allowsHitTesting(false)
                        .task(id: session.cid) {
                            danmu.settings = container.store.danmuSettings
                            danmu.settings.enabled = true
                            await danmu.followBilibili(cid: session.cid, client: container.bilibiliClient) {
                                session.currentTime
                            }
                        }
                }
                #endif
            } else {
                KinoPosterImage(
                    urlString: posterURL,
                    cornerRadius: 0,
                    maxPixelSize: 900,
                    showBorder: false
                )
            }

            if session.subtitleKeys?.media == subtitleManager.boundMediaKey {
                ExternalSubtitleOverlayView(manager: subtitleManager, currentTime: session.currentTime)
            }

            if session.isBuffering && !showHUD && !isRecovering && session.errorMessage == nil {
                KinoBreathingDotsView(color: .white).allowsHitTesting(false)
            }

            // Tap surface to toggle HUD
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(reduceMotion ? nil : KinoTheme.Motion.control) {
                        showHUD.toggle()
                    }
                    if showHUD { scheduleHUDAutoHide() }
                }
                .accessibilityElement()
                .accessibilityLabel(showHUD ? "隐藏播放控制" : "显示播放控制")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    showHUD.toggle()
                    if showHUD { scheduleHUDAutoHide() }
                }

            if let message = session.errorMessage {
                VStack(spacing: 10) {
                    Text(message).font(.caption).lineLimit(3).multilineTextAlignment(.center)
                    HStack {
                        Button("重试", action: onRetry)
                        Button("全屏播放") { onExpandFullscreen(session.currentTime) }
                    }
                    .buttonStyle(.bordered)
                }
                .foregroundStyle(.white)
                .padding()
                .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 52)
            } else if case .recovering(_, let source, _, _) = session.recoveryState {
                VStack(spacing: 10) {
                    KinoIrisLoader(size: 24)
                    Text("正在切换至 \(source)…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .padding(14)
                .background(.black.opacity(0.66), in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 50)
                .allowsHitTesting(false)
            } else if showHUD {
                GeometryReader { proxy in
                    hudOverlay(compact: proxy.size.height < 204)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .transition(.opacity)
            }
            if isRecovering || session.errorMessage != nil {
                VStack {
                    HStack {
                        backButton
                        Spacer()
                    }
                    Spacer()
                }
                .padding(.leading, 8)
                .padding(.top, 4)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipped()
        .onChange(of: scenePhase) { phase in
            if phase == .background { session.saveProgress() }
        }
        .onChange(of: pip.active) { enhancer.setSuspended($0) }
        .alert("画中画", isPresented: Binding(get: { pip.failure != nil }, set: { if !$0 { pip.failure = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(pip.failure ?? "")
        }
        .onChange(of: session.isPlaying) { playing in
            if playing { scheduleHUDAutoHide() } else { showHUD = true }
        }
        .onAppear {
            session.isDanmuEnabled = container.store.danmuSettings.enabled
            scheduleHUDAutoHide()
        }
        .onDisappear {
            hudHideTask?.cancel()
        }
    }

    private var backButton: some View {
        Button {
            KinoHaptics.shared.tap()
            onBack()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .kinoLiquidGlass(tint: nil, interactive: true, clear: true, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        .accessibilityLabel("返回")
    }

    private func hudOverlay(compact: Bool) -> some View {
        VStack(spacing: 0) {
            // Top bar: Back + 5-in-1 Liquid Glass Chrome Capsule
            HStack {
                backButton

                Spacer(minLength: 0)

                KinoGlassGroup(spacing: 4) {
                    HStack(spacing: 2) {
                        AirPlayRoutePickerButton()
                            .frame(width: 32, height: 30)
                            .accessibilityLabel("隔空播放")
                        if AVPictureInPictureController.isPictureInPictureSupported() {
                            hudIconButton(pip.active ? "pip.exit" : "pip.enter") {
                                pip.toggle()
                                scheduleHUDAutoHide()
                            }
                            .accessibilityLabel(pip.active ? "退出画中画" : "画中画")
                        }
                        hudIconButton(
                            session.isDanmuEnabled ? "captions.bubble.fill" : "captions.bubble",
                            tint: session.isDanmuEnabled ? accentPalette.bright : .white
                        ) {
                            session.isDanmuEnabled.toggle()
                            scheduleHUDAutoHide()
                        }
                        .accessibilityLabel(session.isDanmuEnabled ? "关闭弹幕" : "开启弹幕")
                        hudIconButton(
                            subtitleManager.activeTrackName != nil ? "text.bubble.fill" : "text.bubble",
                            tint: subtitleManager.activeTrackName != nil ? accentPalette.bright : .white
                        ) {
                            onOpenSubtitlePicker?()
                        }
                        .accessibilityLabel("字幕选择")
                        Menu {
                            Toggle("智能补帧", isOn: $container.smartFrameInterpolation60FPS)
                            Toggle("影院画质增强", isOn: $container.nativeQualityEnhancement)
                            Toggle("SDR 转 HDR", isOn: $container.sdrToHDREnabled)
                            if container.videoEnhancementConfig.anyFrameProcessingEnabled {
                                Text(enhancer.displaySummary)
                            }
                        } label: {
                            Image(systemName: "gearshape")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 30)
                        }
                        .accessibilityLabel("画质设置")
                    }
                    .kinoChromeCapsuleGroup(padding: 3, tint: nil, clear: true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, compact ? 2 : 10)

            Spacer(minLength: 0)

            // Center 3 circular Liquid Glass transport buttons [↺10] [▶/⏸] [↻10]
            HStack(spacing: 26) {
                Button {
                    KinoHaptics.shared.tap()
                    session.skip(by: -10)
                    scheduleHUDAutoHide()
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .kinoLiquidGlass(tint: nil, interactive: true, clear: true, in: Circle())
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                .accessibilityLabel("快退 10 秒")

                Button {
                    KinoHaptics.shared.tap()
                    session.togglePlayPause()
                    scheduleHUDAutoHide()
                } label: {
                    Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .modifier(KinoSymbolReplaceTransition())
                        .animation(reduceMotion ? nil : KinoTheme.Motion.control, value: session.isPlaying)
                        .frame(width: compact ? 46 : 54, height: compact ? 46 : 54)
                        .overlay {
                            if session.isBuffering { KinoOrbitSpinner(size: compact ? 46 : 54) }
                        }
                        .kinoLiquidGlass(tint: nil, interactive: true, clear: true, in: Circle())
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                .accessibilityLabel(session.isPlaying ? "暂停" : "播放")

                Button {
                    KinoHaptics.shared.tap()
                    session.skip(by: 10)
                    scheduleHUDAutoHide()
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .kinoLiquidGlass(tint: nil, interactive: true, clear: true, in: Circle())
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                .accessibilityLabel("快进 10 秒")
            }

            Spacer(minLength: 0)

            // Bottom time pill + scrub slider + speed + fullscreen expand
            VStack(spacing: compact ? 0 : 6) {
                HStack(spacing: 8) {
                    InlineTimeReadout(preview: scrubPreview, currentTime: session.currentTime, duration: session.duration)
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .kinoLiquidGlass(tint: nil, interactive: false, clear: true, in: Capsule(style: .continuous))

                    Spacer(minLength: 0)

                    Button {
                        KinoHaptics.shared.selection()
                        session.cyclePlaybackRate()
                        scheduleHUDAutoHide()
                    } label: {
                        Text(String(format: "%.3g×", session.playbackRate))
                            .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .kinoLiquidGlass(tint: nil, interactive: true, clear: true, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))

                    Button {
                        KinoHaptics.shared.tap()
                        let pos = session.currentTime
                        session.pause()
                        onExpandFullscreen(pos)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .kinoLiquidGlass(tint: nil, interactive: true, clear: true, in: Circle())
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                    .accessibilityLabel("全屏播放")
                }

                InlineCinemaScrubber(
                    preview: scrubPreview,
                    isEditing: $isScrubbing,
                    currentTime: session.currentTime,
                    duration: session.duration,
                    onCommit: { target in
                        session.seek(to: target)
                        scheduleHUDAutoHide()
                    }
                )
                .id(session.player.map { ObjectIdentifier($0) })
                .disabled(!session.duration.isFinite || session.duration <= 0)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, compact ? 2 : 8)
            .background(
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.62)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
    }

    private func hudIconButton(_ systemImage: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
    }

    private func scheduleHUDAutoHide() {
        hudHideTask?.cancel()
        hudHideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, session.isPlaying, !isScrubbing else { return }
            withAnimation(reduceMotion ? nil : KinoTheme.Motion.control) {
                showHUD = false
            }
        }
    }

}

private struct InlineTimeReadout: View {
    @ObservedObject var preview: PlayerScrubPreview
    let currentTime: TimeInterval
    let duration: TimeInterval

    var body: some View {
        Text("\(PlayerTimeFormatter.formatCompact(preview.time ?? currentTime)) / \(PlayerTimeFormatter.formatCompact(duration))")
    }
}

private struct InlineCinemaScrubber: View {
    let preview: PlayerScrubPreview
    @State private var value: TimeInterval = 0
    @Binding var isEditing: Bool
    @GestureState private var touching = false
    let currentTime: TimeInterval
    let duration: TimeInterval
    let onCommit: (TimeInterval) -> Void

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let shown = isEditing ? value : currentTime
            let fraction = duration > 0 && duration.isFinite ? min(max(shown / duration, 0), 1) : 0
            let thumbSize: CGFloat = isEditing ? 16 : 12
            let trackHeight: CGFloat = isEditing ? 5 : 3.5
            let thumbX = min(width - thumbSize, max(0, CGFloat(fraction) * width - thumbSize / 2))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.24))
                    .frame(height: trackHeight)
                Capsule()
                    .fill(Color.white)
                    .frame(width: max(thumbSize / 2, width * CGFloat(fraction)), height: trackHeight)
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .offset(x: thumbX)
            }
            .frame(height: 28)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touching) { _, active, _ in active = true }
                    .onChanged { gesture in
                        guard duration.isFinite, duration > 0 else { return }
                        if !isEditing { isEditing = true }
                        let pct = min(max(gesture.location.x / width, 0), 1)
                        value = Double(pct) * duration
                        preview.update(value)
                    }
                    .onEnded { gesture in
                        guard duration.isFinite, duration > 0 else { return }
                        let pct = min(max(gesture.location.x / width, 0), 1)
                        let target = Double(pct) * duration
                        preview.update(nil)
                        isEditing = false
                        onCommit(target)
                    }
            )
        }
        .frame(height: 28)
        .onChange(of: touching) { active in
            if !active { preview.update(nil); isEditing = false }
        }
        .onDisappear { preview.update(nil); isEditing = false }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(PlayerTimeFormatter.formatCompact(currentTime)) / \(PlayerTimeFormatter.formatCompact(duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onCommit(min(duration, currentTime + 10))
            case .decrement: onCommit(max(0, currentTime - 10))
            @unknown default: break
            }
        }
    }
}
