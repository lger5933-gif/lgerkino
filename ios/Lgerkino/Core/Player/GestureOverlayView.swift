import AVFoundation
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
    case holdSpeed(Float)
    case playPausePulse(isPlaying: Bool)
}

// MARK: - Full-Featured Infuse x Bilibili Gesture Overlay

public struct PlayerGestureOverlayView: View {
    @ObservedObject var coordinator: PlayerCoordinator
    @Binding var isHUDVisible: Bool
    @Binding var isScreenLocked: Bool
    let onUserInteraction: () -> Void

    @State private var feedback: PlayerGestureFeedback = .none
    @State private var pulseDismissTask: Task<Void, Never>?

    public init(
        coordinator: PlayerCoordinator,
        isHUDVisible: Binding<Bool>,
        isScreenLocked: Binding<Bool>,
        onUserInteraction: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self._isHUDVisible = isHUDVisible
        self._isScreenLocked = isScreenLocked
        self.onUserInteraction = onUserInteraction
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
                    withAnimation(KinoTheme.Motion.standard) {
                        isHUDVisible.toggle()
                    }
                    onUserInteraction()
                },
                onDoubleTap: {
                    KinoHaptics.shared.tap()
                    coordinator.togglePlayPause()
                    triggerPlayPausePulse(isPlaying: coordinator.isPlaying)
                    onUserInteraction()
                },
                onHoldSpeedBegin: {
                    coordinator.beginHoldSpeed()
                    withAnimation(KinoTheme.Motion.standard) {
                        feedback = .holdSpeed(coordinator.activeHoldSpeed)
                    }
                },
                onHoldSpeedEnd: {
                    coordinator.endHoldSpeed()
                    withAnimation(KinoTheme.Motion.standard) {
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
                    withAnimation(KinoTheme.Motion.standard) {
                        feedback = .none
                    }
                    onUserInteraction()
                },
                onGestureEnd: {
                    withAnimation(KinoTheme.Motion.standard) {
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

        case .holdSpeed(let rate):
            VStack {
                HStack(spacing: 8) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                    Text(String(format: "%.1fx 倍速快进中", rate))
                        .font(KinoTheme.Typography.telemetry)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.78, highlighted: true)
                .padding(.top, 26)
                Spacer()
            }
            .transition(.move(edge: .top).combined(with: .opacity))

        case .seek(let target, let delta, let total):
            VStack {
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        Text(PlayerTimeFormatter.format(target))
                            .font(.system(size: 18, weight: .semibold).monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        if total > 0 {
                            Text("/ \(PlayerTimeFormatter.format(total))")
                                .font(.system(size: 14, weight: .medium).monospacedDigit())
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }
                    }
                    Text(PlayerTimeFormatter.formatSignedDelta(delta))
                        .font(KinoTheme.Typography.telemetry)
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.80, highlighted: true)
                .padding(.top, 28)
                Spacer()
            }
            .transition(.opacity)

        case .brightness(let value):
            meterCapsule(icon: value > 0.5 ? "sun.max.fill" : "sun.min.fill", label: "亮度", value: value)
                .transition(.opacity)

        case .volume(let value):
            meterCapsule(
                icon: value <= 0.01 ? "speaker.slash.fill" : (value > 0.55 ? "speaker.wave.3.fill" : "speaker.wave.1.fill"),
                label: "音量",
                value: value
            )
            .transition(.opacity)

        case .playPausePulse(let playing):
            Image(systemName: playing ? "play.fill" : "pause.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(KinoTheme.Palette.amberBright)
                .frame(width: 68, height: 68)
                .kinoGlassCard(cornerRadius: 34, tintOpacity: 0.78, highlighted: true)
                .transition(.scale(scale: 0.82).combined(with: .opacity))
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
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.80)
        .accessibilityLabel("\(label) \(Int(value * 100))%")
    }

    private func triggerPlayPausePulse(isPlaying: Bool) {
        pulseDismissTask?.cancel()
        withAnimation(KinoTheme.Motion.press) {
            feedback = .playPausePulse(isPlaying: isPlaying)
        }
        pulseDismissTask = Task {
            try? await Task.sleep(nanoseconds: 520_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(KinoTheme.Motion.standard) {
                if case .playPausePulse = feedback {
                    feedback = .none
                }
            }
        }
    }
}

// MARK: - Zero-Conflict UIKit Gesture Capture Surface

#if canImport(UIKit)
private struct UIKitPlayerGestureSurface: UIViewRepresentable {
    var isLocked: Bool
    var isLive: Bool
    var currentTimeProvider: () -> TimeInterval
    var durationProvider: () -> TimeInterval

    var onSingleTap: () -> Void
    var onDoubleTap: () -> Void
    var onHoldSpeedBegin: () -> Void
    var onHoldSpeedEnd: () -> Void
    var onBrightnessChange: (Float) -> Void
    var onVolumeChange: (Float) -> Void
    var onSeekPreview: (TimeInterval, TimeInterval, TimeInterval) -> Void
    var onSeekCommit: (TimeInterval) -> Void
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

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)

        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.36
        longPress.allowableMovement = 24

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator

        view.addGestureRecognizer(singleTap)
        view.addGestureRecognizer(doubleTap)
        view.addGestureRecognizer(longPress)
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

        init(parent: UIKitPlayerGestureSurface) {
            self.parent = parent
        }

        private var systemVolumeSlider: UISlider? {
            volumeView?.subviews.compactMap { $0 as? UISlider }.first
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            parent.onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard !parent.isLocked else {
                parent.onSingleTap()
                return
            }
            parent.onDoubleTap()
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard !parent.isLocked, !parent.isLive else { return }
            switch gesture.state {
            case .began:
                parent.onHoldSpeedBegin()
            case .ended, .cancelled, .failed:
                parent.onHoldSpeedEnd()
            default:
                break
            }
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard !parent.isLocked, let view = gesture.view else { return }
            let translation = gesture.translation(in: view)

            switch gesture.state {
            case .began:
                activeAxis = .undecided
                startBrightness = Float(UIScreen.main.brightness)
                startVolume = systemVolumeSlider?.value ?? AVAudioSession.sharedInstance().outputVolume
                startSeekTime = parent.currentTimeProvider()
                previewTargetTime = startSeekTime

            case .changed:
                if activeAxis == .undecided {
                    let absX = abs(translation.x)
                    let absY = abs(translation.y)
                    guard max(absX, absY) >= 10 else { return }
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
                    parent.onBrightnessChange(next)

                case .volume:
                    let sensitivity = max(view.bounds.height * 0.55, 180)
                    let next = min(max(startVolume - Float(translation.y / sensitivity), 0), 1)
                    systemVolumeSlider?.value = next
                    parent.onVolumeChange(next)

                case .seek:
                    let duration = parent.durationProvider()
                    let fullSwipeSeconds = min(max(duration * 0.35, 90), 240)
                    let width = max(view.bounds.width, 320)
                    let delta = TimeInterval(translation.x / width) * fullSwipeSeconds
                    let target = duration > 0
                        ? min(max(startSeekTime + delta, 0), duration)
                        : max(startSeekTime + delta, 0)
                    previewTargetTime = target
                    parent.onSeekPreview(target, target - startSeekTime, duration)

                case .undecided:
                    break
                }

            case .ended, .cancelled, .failed:
                if activeAxis == .seek {
                    parent.onSeekCommit(previewTargetTime)
                } else {
                    parent.onGestureEnd()
                }
                activeAxis = .undecided

            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            // Avoid interfering with iOS top/bottom system edge swipes
            guard let view = gestureRecognizer.view else { return true }
            let loc = gestureRecognizer.location(in: view)
            let edgeMargin: CGFloat = 24
            return loc.y > edgeMargin && loc.y < (view.bounds.height - edgeMargin)
        }
    }
}
#endif
