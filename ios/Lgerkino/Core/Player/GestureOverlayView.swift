import AVFoundation
import Combine
import MediaPlayer
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Gesture Feedback Overlay Model

public enum PlayerGestureFeedback: Equatable {
    case none
    case brightness(Float)      // 0...1
    case volume(Float)          // 0...1
    case seek(target: TimeInterval, delta: TimeInterval, duration: TimeInterval)
    case holdSpeed(rate: Float, lockProgress: CGFloat, isLockArmed: Bool)
    case playPausePulse(isPlaying: Bool)
    case quickSkip(delta: Int, burstId: Int)
    case edgeBack(progress: CGFloat)
}

// MARK: - Full-Featured Infuse x Bilibili Gesture Overlay

public struct PlayerGestureOverlayView: View {
    @ObservedObject var coordinator: PlayerCoordinator
    @Binding var isHUDVisible: Bool
    @Binding var isScreenLocked: Bool
    let onUserInteraction: () -> Void
    let onEdgeSwipeBack: (() -> Void)?

    @State private var feedback: PlayerGestureFeedback = .none
    @State private var pulseDismissTask: Task<Void, Never>?
    @State private var skipBurstCounter: Int = 0

    public init(
        coordinator: PlayerCoordinator,
        isHUDVisible: Binding<Bool>,
        isScreenLocked: Binding<Bool>,
        onUserInteraction: @escaping () -> Void,
        onEdgeSwipeBack: (() -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self._isHUDVisible = isHUDVisible
        self._isScreenLocked = isScreenLocked
        self.onUserInteraction = onUserInteraction
        self.onEdgeSwipeBack = onEdgeSwipeBack
    }

    public var body: some View {
        ZStack {
            #if canImport(UIKit)
            UIKitPlayerGestureSurface(
                isLocked: isScreenLocked,
                isLive: coordinator.currentRequest?.isLive ?? false,
                currentTimeProvider: { coordinator.currentTime },
                durationProvider: { coordinator.duration },
                onSingleTap: {
                    withAnimation(KinoTheme.Motion.snappy) {
                        isHUDVisible.toggle()
                    }
                    onUserInteraction()
                },
                onDoubleTapAtZone: { zone in
                    let isLive = coordinator.currentRequest?.isLive ?? false
                    switch zone {
                    case .left where !isLive:
                        KinoHaptics.shared.soft()
                        coordinator.seekBy(delta: -10)
                        triggerQuickSkipFeedback(delta: -10)
                        onUserInteraction()
                    case .right where !isLive:
                        KinoHaptics.shared.soft()
                        coordinator.seekBy(delta: 10)
                        triggerQuickSkipFeedback(delta: 10)
                        onUserInteraction()
                    default:
                        KinoHaptics.shared.tap()
                        coordinator.togglePlayPause()
                        triggerPlayPausePulse(isPlaying: coordinator.isPlaying)
                        onUserInteraction()
                    }
                },
                onHoldSpeedBegin: {
                    coordinator.beginHoldSpeed()
                    withAnimation(KinoTheme.Motion.snappy) {
                        feedback = .holdSpeed(rate: coordinator.activeHoldSpeed, lockProgress: 0, isLockArmed: false)
                    }
                },
                onHoldSpeedDrag: { progress, armed in
                    feedback = .holdSpeed(rate: coordinator.activeHoldSpeed, lockProgress: progress, isLockArmed: armed)
                },
                onHoldSpeedLock: {
                    coordinator.lockHoldSpeed()
                    withAnimation(KinoTheme.Motion.snappy) {
                        feedback = .none
                    }
                },
                onHoldSpeedEnd: {
                    coordinator.endHoldSpeed()
                    withAnimation(KinoTheme.Motion.snappy) {
                        feedback = .none
                    }
                },
                onBrightnessChange: { value in
                    feedback = .brightness(value)
                },
                onVolumeChange: { value in
                    feedback = .volume(value)
                },
                onSeekPreview: { target, delta, total in
                    feedback = .seek(target: target, delta: delta, duration: total)
                },
                onSeekCommit: { target in
                    coordinator.seek(to: target, autoPlay: coordinator.isPlaying)
                    KinoHaptics.shared.soft()
                    withAnimation(KinoTheme.Motion.snappy) {
                        feedback = .none
                    }
                    onUserInteraction()
                },
                onEdgeSwipeProgress: { progress in
                    feedback = .edgeBack(progress: progress)
                },
                onEdgeSwipeBack: onEdgeSwipeBack.map { closeAction in
                    {
                        feedback = .none
                        closeAction()
                    }
                },
                onGestureEnd: {
                    withAnimation(KinoTheme.Motion.snappy) {
                        if case .holdSpeed = feedback { return }
                        feedback = .none
                    }
                }
            )
            #endif

            // Floating visual telemetry capsules driven by live gesture state
            feedbackHUD
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var feedbackHUD: some View {
        switch feedback {
        case .none:
            EmptyView()

        case .holdSpeed(let rate, let lockProgress, let isLockArmed):
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    if isLockArmed {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    } else {
                        HoldSpeedChevronWave()
                    }
                    Text(String(format: "%.1fx", rate))
                        .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(isLockArmed ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)

                    Rectangle()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 1, height: 12)

                    HStack(spacing: 4) {
                        Image(systemName: isLockArmed ? "checkmark.circle.fill" : "arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isLockArmed ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                            .offset(y: isLockArmed ? 0 : lockProgress * 2.5)
                        Text(isLockArmed ? "松手锁定" : "下滑锁定")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isLockArmed ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8.5)
                .kinoLiquidGlass(
                    tint: isLockArmed ? KinoTheme.Palette.amber.opacity(0.32) : nil,
                    interactive: false,
                    clear: true,
                    in: Capsule(style: .continuous)
                )
                .scaleEffect(isLockArmed ? 1.04 : 1.0)
                .animation(KinoTheme.Motion.snappy, value: isLockArmed)
                .padding(.top, isHUDVisible ? 68 : 26)
                Spacer()
            }
            .transition(.move(edge: .top).combined(with: .opacity))

        case .seek(let target, let delta, let total):
            VStack {
                VStack(spacing: 3) {
                    HStack(spacing: 6) {
                        Text(PlayerTimeFormatter.format(target))
                            .font(.system(size: 18, weight: .semibold).monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        if total > 0 {
                            Text("/ \(PlayerTimeFormatter.format(total))")
                                .font(.system(size: 13.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }
                    }
                    Text(PlayerTimeFormatter.formatSignedDelta(delta))
                        .font(KinoTheme.Typography.telemetry)
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .kinoLiquidGlass(tint: nil, interactive: false, clear: true, in: RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous))
                .padding(.top, isHUDVisible ? 68 : 28)
                Spacer()
            }
            .transition(.opacity.combined(with: .scale(scale: 0.94)))

        case .brightness(let value):
            meterCapsule(icon: value > 0.5 ? "sun.max.fill" : "sun.min.fill", label: "亮度", value: value)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))

        case .volume(let value):
            meterCapsule(
                icon: value <= 0.01 ? "speaker.slash.fill" : (value > 0.55 ? "speaker.wave.3.fill" : "speaker.wave.1.fill"),
                label: "音量",
                value: value
            )
            .transition(.opacity.combined(with: .scale(scale: 0.94)))

        case .playPausePulse(let playing):
            Image(systemName: playing ? "play.fill" : "pause.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(KinoTheme.Palette.amberBright)
                .frame(width: 66, height: 66)
                .kinoLiquidGlass(tint: nil, interactive: false, clear: true, in: Circle())
                .transition(.scale(scale: 0.78).combined(with: .opacity))

        case .quickSkip(let delta, let burstId):
            HStack {
                if delta > 0 { Spacer() }
                VStack(spacing: 5) {
                    Image(systemName: delta < 0 ? "gobackward.10" : "goforward.10")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                    Text(delta < 0 ? "-10s" : "+10s")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                }
                .frame(width: 78, height: 78)
                .kinoLiquidGlass(tint: nil, interactive: false, clear: true, in: Circle())
                .padding(.horizontal, 36)
                .id(burstId)
                if delta < 0 { Spacer() }
            }
            .transition(.scale(scale: 0.76).combined(with: .opacity))

        case .edgeBack(let progress):
            HStack {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(progress >= 0.75 ? KinoTheme.Palette.amberBright : .white)
                    if progress >= 0.6 {
                        Text("松手返回")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .kinoLiquidGlass(tint: nil, interactive: false, clear: true, in: Capsule(style: .continuous))
                .offset(x: 10 + progress * 20)
                .opacity(Double(min(1, 0.35 + progress * 0.65)))
                Spacer()
            }
            .transition(.opacity)
        }
    }

    private func meterCapsule(icon: String, label: String, value: Float) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(KinoTheme.Palette.amber)
                .frame(width: 20)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.14))
                    Capsule(style: .continuous)
                        .fill(KinoTheme.Palette.amberButtonGradient)
                        .frame(width: max(4, geo.size.width * CGFloat(min(max(value, 0), 1))))
                }
            }
            .frame(width: 118, height: 5)

            Text("\(Int((min(max(value, 0), 1) * 100).rounded()))%")
                .font(KinoTheme.Typography.telemetry)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .kinoLiquidGlass(tint: nil, interactive: false, clear: true, in: Capsule(style: .continuous))
        .accessibilityLabel("\(label) \(Int(value * 100))%")
    }

    private func triggerPlayPausePulse(isPlaying: Bool) {
        pulseDismissTask?.cancel()
        withAnimation(KinoTheme.Motion.bouncy) {
            feedback = .playPausePulse(isPlaying: isPlaying)
        }
        pulseDismissTask = Task {
            try? await Task.sleep(nanoseconds: 460_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(KinoTheme.Motion.snappy) {
                if case .playPausePulse = feedback {
                    feedback = .none
                }
            }
        }
    }

    private func triggerQuickSkipFeedback(delta: Int) {
        pulseDismissTask?.cancel()
        skipBurstCounter &+= 1
        let id = skipBurstCounter
        withAnimation(KinoTheme.Motion.bouncy) {
            feedback = .quickSkip(delta: delta, burstId: id)
        }
        pulseDismissTask = Task {
            try? await Task.sleep(nanoseconds: 520_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(KinoTheme.Motion.snappy) {
                if case .quickSkip(_, let currentId) = feedback, currentId == id {
                    feedback = .none
                }
            }
        }
    }
}

private struct HoldSpeedChevronWave: View {
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<3, id: \.self) { idx in
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                    .opacity(pulse ? 1.0 : 0.25)
                    .animation(
                        .easeInOut(duration: 0.42)
                            .repeatForever(autoreverses: true)
                            .delay(Double(idx) * 0.14),
                        value: pulse
                    )
            }
        }
        .onAppear { pulse = true }
    }
}

// MARK: - Zero-Conflict Low-Latency UIKit Gesture Capture Surface

#if canImport(UIKit)
private enum PlayerTapZone {
    case left
    case center
    case right
}

private struct UIKitPlayerGestureSurface: UIViewRepresentable {
    var isLocked: Bool
    var isLive: Bool
    var currentTimeProvider: () -> TimeInterval
    var durationProvider: () -> TimeInterval

    var onSingleTap: () -> Void
    var onDoubleTapAtZone: (PlayerTapZone) -> Void
    var onHoldSpeedBegin: () -> Void
    var onHoldSpeedDrag: (CGFloat, Bool) -> Void
    var onHoldSpeedLock: () -> Void
    var onHoldSpeedEnd: () -> Void
    var onBrightnessChange: (Float) -> Void
    var onVolumeChange: (Float) -> Void
    var onSeekPreview: (TimeInterval, TimeInterval, TimeInterval) -> Void
    var onSeekCommit: (TimeInterval) -> Void
    var onEdgeSwipeProgress: (CGFloat) -> Void
    var onEdgeSwipeBack: (() -> Void)?
    var onGestureEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = false

        // Hidden MPVolumeView suppresses Apple's intrusive system volume banner during right-edge pan
        let volumeView = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        volumeView.alpha = 0.001
        view.addSubview(volumeView)
        context.coordinator.volumeView = volumeView

        // Single fast tap recognizer with manual 200ms double-tap window (nearly 2x faster than UIKit's 350ms require(toFail:))
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false

        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.30
        longPress.allowableMovement = 24
        longPress.delegate = context.coordinator

        let edgePan = UIScreenEdgePanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleEdgePan(_:)))
        edgePan.edges = .left
        edgePan.delegate = context.coordinator

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.require(toFail: edgePan)

        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(longPress)
        view.addGestureRecognizer(edgePan)
        view.addGestureRecognizer(pan)

        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        enum PanAxis {
            case undecided
            case brightness
            case volume
            case seek
        }

        var parent: UIKitPlayerGestureSurface
        weak var volumeView: MPVolumeView?

        private var activeAxis: PanAxis = .undecided
        private var startBrightness: Float = 0.5
        private var startVolume: Float = 0.5
        private var startSeekTime: TimeInterval = 0
        private var previewTargetTime: TimeInterval = 0
        private var lastReportedPercent: Int = -1
        private var lastReportedSeekSecond: Int = -1
        private var pendingSingleTapWork: DispatchWorkItem?
        private var lastTapTimestamp: CFTimeInterval = 0
        private var lastTapPoint: CGPoint = .zero
        private var isHoldingSpeed: Bool = false
        private var holdStartPoint: CGPoint = .zero
        private var isHoldLockArmed: Bool = false
        private var lastReportedLockProgress: Int = -1
        private static let holdLockSwipeThreshold: CGFloat = 56

        init(parent: UIKitPlayerGestureSurface) {
            self.parent = parent
        }

        private var systemVolumeSlider: UISlider? {
            volumeView?.subviews.compactMap { $0 as? UISlider }.first
        }

        private static let doubleTapInterval: TimeInterval = 0.22

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            let now = CACurrentMediaTime()
            let point = gesture.location(in: view)

            // When locked, single tap immediately toggles lock pill with zero delay
            if parent.isLocked {
                pendingSingleTapWork?.cancel()
                pendingSingleTapWork = nil
                lastTapTimestamp = 0
                parent.onSingleTap()
                return
            }

            let dt = now - lastTapTimestamp
            let dist = hypot(point.x - lastTapPoint.x, point.y - lastTapPoint.y)

            if dt <= Self.doubleTapInterval && dist <= 72 {
                // Fast double-tap detected!
                pendingSingleTapWork?.cancel()
                pendingSingleTapWork = nil
                lastTapTimestamp = 0

                let width = max(view.bounds.width, 1)
                let relX = point.x / width
                let zone: PlayerTapZone
                if relX < 0.30 {
                    zone = .left
                } else if relX > 0.70 {
                    zone = .right
                } else {
                    zone = .center
                }
                parent.onDoubleTapAtZone(zone)
            } else {
                lastTapTimestamp = now
                lastTapPoint = point
                pendingSingleTapWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pendingSingleTapWork = nil
                    self.lastTapTimestamp = 0
                    self.parent.onSingleTap()
                }
                pendingSingleTapWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.doubleTapInterval, execute: work)
            }
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard !parent.isLocked, !parent.isLive, let view = gesture.view else { return }
            pendingSingleTapWork?.cancel()
            pendingSingleTapWork = nil
            switch gesture.state {
            case .began:
                isHoldingSpeed = true
                isHoldLockArmed = false
                lastReportedLockProgress = 0
                holdStartPoint = gesture.location(in: view)
                parent.onHoldSpeedBegin()
            case .changed:
                guard isHoldingSpeed else { return }
                let dy = gesture.location(in: view).y - holdStartPoint.y
                let progress = min(max(dy / Self.holdLockSwipeThreshold, 0), 1)
                let armed = dy >= Self.holdLockSwipeThreshold
                if armed != isHoldLockArmed {
                    isHoldLockArmed = armed
                    MainActor.assumeIsolated {
                        KinoHaptics.shared.selection()
                    }
                }
                let quantized = Int((progress * 20).rounded())
                if quantized != lastReportedLockProgress || armed {
                    lastReportedLockProgress = quantized
                    parent.onHoldSpeedDrag(progress, armed)
                }
            case .ended:
                guard isHoldingSpeed else { return }
                let shouldLock = isHoldLockArmed
                isHoldingSpeed = false
                isHoldLockArmed = false
                lastReportedLockProgress = -1
                if shouldLock {
                    parent.onHoldSpeedLock()
                } else {
                    parent.onHoldSpeedEnd()
                }
            case .cancelled, .failed:
                guard isHoldingSpeed else { return }
                isHoldingSpeed = false
                isHoldLockArmed = false
                lastReportedLockProgress = -1
                parent.onHoldSpeedEnd()
            default:
                break
            }
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard !parent.isLocked, !isHoldingSpeed, let view = gesture.view else { return }
            pendingSingleTapWork?.cancel()
            pendingSingleTapWork = nil
            let translation = gesture.translation(in: view)

            switch gesture.state {
            case .began:
                activeAxis = .undecided
                startBrightness = Float(UIScreen.main.brightness)
                startVolume = systemVolumeSlider?.value ?? AVAudioSession.sharedInstance().outputVolume
                startSeekTime = parent.currentTimeProvider()
                previewTargetTime = startSeekTime
                lastReportedPercent = -1
                lastReportedSeekSecond = -1

            case .changed:
                if activeAxis == .undecided {
                    let absX = abs(translation.x)
                    let absY = abs(translation.y)
                    guard max(absX, absY) >= 14 else { return }
                    if absX > absY * 1.15 {
                        activeAxis = parent.isLive ? .undecided : .seek
                    } else {
                        let startX = gesture.location(in: view).x
                        activeAxis = startX < view.bounds.midX ? .brightness : .volume
                    }
                }

                switch activeAxis {
                case .brightness:
                    let sensitivity = max(view.bounds.height * 0.55, 180)
                    let next = min(max(startBrightness - Float(translation.y / sensitivity), 0), 1)
                    UIScreen.main.brightness = CGFloat(next)
                    let pct = Int((next * 100).rounded())
                    if pct != lastReportedPercent {
                        lastReportedPercent = pct
                        parent.onBrightnessChange(next)
                    }

                case .volume:
                    let sensitivity = max(view.bounds.height * 0.55, 180)
                    let next = min(max(startVolume - Float(translation.y / sensitivity), 0), 1)
                    systemVolumeSlider?.value = next
                    let pct = Int((next * 100).rounded())
                    if pct != lastReportedPercent {
                        lastReportedPercent = pct
                        parent.onVolumeChange(next)
                    }

                case .seek:
                    let duration = parent.durationProvider()
                    let fullSwipeSeconds = min(max(duration * 0.35, 90), 240)
                    let width = max(view.bounds.width, 320)
                    let delta = TimeInterval(translation.x / width) * fullSwipeSeconds
                    let target = duration > 0
                        ? min(max(startSeekTime + delta, 0), duration)
                        : max(startSeekTime + delta, 0)
                    previewTargetTime = target
                    let roundedSec = Int(target.rounded())
                    if roundedSec != lastReportedSeekSecond {
                        lastReportedSeekSecond = roundedSec
                        parent.onSeekPreview(target, target - startSeekTime, duration)
                    }

                case .undecided:
                    break
                }

            case .ended, .cancelled, .failed:
                if gesture.state == .ended && activeAxis == .seek {
                    parent.onSeekCommit(previewTargetTime)
                } else {
                    parent.onGestureEnd()
                }
                activeAxis = .undecided

            default:
                break
            }
        }

        @objc func handleEdgePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard !parent.isLocked, let onBack = parent.onEdgeSwipeBack, let view = gesture.view else { return }
            pendingSingleTapWork?.cancel()
            pendingSingleTapWork = nil
            let translation = gesture.translation(in: view)
            let velocity = gesture.velocity(in: view)

            switch gesture.state {
            case .began, .changed:
                let progress = min(max(translation.x / 72.0, 0), 1)
                parent.onEdgeSwipeProgress(progress)
            case .ended:
                if (translation.x >= 56 || velocity.x >= 420) && translation.x > abs(translation.y) * 0.8 {
                    MainActor.assumeIsolated {
                        KinoHaptics.shared.tap()
                    }
                    onBack()
                } else {
                    parent.onGestureEnd()
                }
            case .cancelled, .failed:
                parent.onGestureEnd()
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            // Avoid interfering with iOS top/bottom system edge swipes
            guard let view = gestureRecognizer.view else { return true }
            if gestureRecognizer is UIScreenEdgePanGestureRecognizer {
                return !parent.isLocked && parent.onEdgeSwipeBack != nil
            }
            let loc = gestureRecognizer.location(in: view)
            let edgeMargin: CGFloat = 24
            if gestureRecognizer is UIPanGestureRecognizer, parent.onEdgeSwipeBack != nil, loc.x < 26 {
                return false
            }
            return loc.y > edgeMargin && loc.y < (view.bounds.height - edgeMargin)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }
}
#endif
