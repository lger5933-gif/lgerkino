import Foundation
import QuartzCore
#if canImport(UIKit)
import UIKit
#endif

// MARK: - ProMotion 120Hz Refresh Rate Policy (Pure, Unit-Testable)

public struct ProMotionFrameRateSpec: Equatable, Sendable {
    public let minimum: Float
    public let maximum: Float
    public let preferred: Float

    public init(minimum: Float, maximum: Float, preferred: Float) {
        self.minimum = minimum
        self.maximum = maximum
        self.preferred = preferred
    }
}

public enum ProMotionRatePolicy {
    /// Resolves the `CAFrameRateRange` for Apple ProMotion LTPO panels without defeating idle power-saving:
    /// - Static browsing lets iOS ProMotion drop down to 10–24Hz when idle and ramp to full 120Hz on touch/scroll.
    /// - 60fps interpolated playback requests 60...120Hz preferred 120Hz (exact 2x integer cadence).
    /// - Standard playback allows LTPO 24...120Hz so 24/30fps video plays cleanly without locking the display at 60–120Hz.
    /// - Gracefully caps to 60Hz under Low Power Mode, serious/critical thermal pressure, or 60Hz panels.
    public static func resolveRange(
        screenMaxFPS: Int,
        proMotionEnabled: Bool,
        isPlaybackActive: Bool,
        isInterpolating60FPS: Bool,
        thermalState: ProcessInfo.ThermalState,
        isLowPowerMode: Bool
    ) -> ProMotionFrameRateSpec {
        let supports120 = screenMaxFPS >= 120
        let underPressure = isLowPowerMode || thermalState == .serious || thermalState == .critical

        guard supports120 && proMotionEnabled && !underPressure else {
            return ProMotionFrameRateSpec(minimum: 24, maximum: 60, preferred: 60)
        }

        if isPlaybackActive {
            if isInterpolating60FPS {
                // 60...120Hz preferred 120Hz: exact 2x integer cadence for 60fps interpolated video.
                return ProMotionFrameRateSpec(minimum: 60, maximum: 120, preferred: 120)
            }
            // Non-interpolated playback: allow LTPO to match native 24/30/60fps without pinning 60Hz+ minimum.
            return ProMotionFrameRateSpec(minimum: 24, maximum: 120, preferred: 120)
        }

        // Browsing & scrolling: never force a high minimum floor (was 80Hz, which prevented LTPO 10–24Hz standby).
        return ProMotionFrameRateSpec(minimum: 24, maximum: 120, preferred: 120)
    }

    /// True only when an active `CADisplayLink` is genuinely needed.
    /// During static browsing, UIKit/SwiftUI natively drives ProMotion up to 120Hz on scroll/animation and drops
    /// to 10–24Hz at rest — keeping a permanent CADisplayLink running drained battery and heated the device.
    public static func requiresActiveDisplayLink(
        isAppActive: Bool,
        screenMaxFPS: Int,
        proMotionEnabled: Bool,
        isPlaybackActive: Bool,
        isInterpolating60FPS: Bool,
        isMeasuringTelemetry: Bool,
        thermalState: ProcessInfo.ThermalState,
        isLowPowerMode: Bool
    ) -> Bool {
        guard isAppActive else { return false }
        let underPressure = isLowPowerMode || thermalState == .serious || thermalState == .critical
        if isPlaybackActive && isInterpolating60FPS && proMotionEnabled && screenMaxFPS >= 120 && !underPressure {
            return true
        }
        return isPlaybackActive && isMeasuringTelemetry
    }
}

// MARK: - Hardware ProMotion Display Pacer

/// Manages ProMotion refresh hints on LTPO panels without keeping a permanent idle `CADisplayLink` alive.
/// - Browsing: zero CADisplayLink overhead (iOS native ProMotion ramps to 120Hz during scroll and drops to 10Hz at rest).
/// - 60fps interpolated playback / active telemetry HUD: drives a lightweight `CADisplayLink` for integer cadence & live Hz readout.
@MainActor
public final class ProMotionDisplayPacer: ObservableObject {
    public static let shared = ProMotionDisplayPacer()

    @Published public private(set) var hardwareMaxHz: Int = 60
    @Published public private(set) var requestedHz: Int = 60
    @Published public private(set) var measuredHz: Double = 60

    public private(set) var isEnabled: Bool = true
    public private(set) var isPlaybackActive: Bool = false
    public private(set) var isInterpolating60FPS: Bool = false
    public private(set) var isMeasuringTelemetry: Bool = false
    private var isAppActive: Bool = true

    #if canImport(UIKit)
    private var displayLink: CADisplayLink?
    private var proxy: DisplayLinkTarget?
    private var smoothedHz: Double = 0
    private var lastPublishTime: CFTimeInterval = 0
    private var thermalObserver: NSObjectProtocol?
    private var powerObserver: NSObjectProtocol?

    @MainActor
    private final class DisplayLinkTarget: NSObject {
        weak var owner: ProMotionDisplayPacer?

        init(owner: ProMotionDisplayPacer) {
            self.owner = owner
        }

        @objc func onDisplayTick(_ link: CADisplayLink) {
            owner?.handleTick(link)
        }
    }
    #endif

    private init() {
        #if canImport(UIKit)
        hardwareMaxHz = UIScreen.main.maximumFramesPerSecond
        measuredHz = Double(hardwareMaxHz)
        requestedHz = hardwareMaxHz

        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcileDisplayLink()
            }
        }

        powerObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcileDisplayLink()
            }
        }
        #endif
    }

    public func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        reconcileDisplayLink()
    }

    public func setAppActive(_ active: Bool) {
        guard isAppActive != active else { return }
        isAppActive = active
        reconcileDisplayLink()
    }

    public func setPlaybackState(active: Bool, interpolating60FPS: Bool) {
        guard isPlaybackActive != active || isInterpolating60FPS != interpolating60FPS else { return }
        isPlaybackActive = active
        isInterpolating60FPS = interpolating60FPS
        if !active {
            isMeasuringTelemetry = false
        }
        reconcileDisplayLink()
    }

    public func setTelemetryMeasuring(_ measuring: Bool) {
        guard isMeasuringTelemetry != measuring else { return }
        isMeasuringTelemetry = measuring
        reconcileDisplayLink()
    }

    private func reconcileDisplayLink() {
        #if canImport(UIKit)
        let screenMax = UIScreen.main.maximumFramesPerSecond
        hardwareMaxHz = screenMax
        let thermalState = ProcessInfo.processInfo.thermalState
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

        let spec = ProMotionRatePolicy.resolveRange(
            screenMaxFPS: screenMax,
            proMotionEnabled: isEnabled,
            isPlaybackActive: isPlaybackActive,
            isInterpolating60FPS: isInterpolating60FPS,
            thermalState: thermalState,
            isLowPowerMode: lowPower
        )
        requestedHz = Int(spec.preferred.rounded())

        let shouldRun = ProMotionRatePolicy.requiresActiveDisplayLink(
            isAppActive: isAppActive,
            screenMaxFPS: screenMax,
            proMotionEnabled: isEnabled,
            isPlaybackActive: isPlaybackActive,
            isInterpolating60FPS: isInterpolating60FPS,
            isMeasuringTelemetry: isMeasuringTelemetry,
            thermalState: thermalState,
            isLowPowerMode: lowPower
        )
        if !shouldRun {
            stopDisplayLink()
            measuredHz = Double(min(screenMax, requestedHz))
            return
        }

        if displayLink == nil {
            let target = DisplayLinkTarget(owner: self)
            let link = CADisplayLink(target: target, selector: #selector(DisplayLinkTarget.onDisplayTick(_:)))
            link.add(to: .main, forMode: .common)
            self.proxy = target
            self.displayLink = link
            self.smoothedHz = Double(spec.preferred)
            self.lastPublishTime = CACurrentMediaTime()
        }

        displayLink?.preferredFrameRateRange = CAFrameRateRange(
            minimum: spec.minimum,
            maximum: spec.maximum,
            preferred: spec.preferred
        )
        #endif
    }

    #if canImport(UIKit)
    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        proxy = nil
        smoothedHz = 0
    }

    private func handleTick(_ link: CADisplayLink) {
        let dt = link.targetTimestamp - link.timestamp
        guard dt > 0.002, dt < 0.1 else { return }
        let instantHz = min(Double(hardwareMaxHz), 1.0 / dt)
        if smoothedHz <= 0 {
            smoothedHz = instantHz
        } else {
            smoothedHz = smoothedHz * 0.88 + instantHz * 0.12
        }

        // Throttle @Published updates to ~2Hz so SwiftUI observers never incur 120Hz redraw overhead.
        let now = CACurrentMediaTime()
        if now - lastPublishTime >= 0.5 {
            lastPublishTime = now
            let rounded = (smoothedHz * 10).rounded() / 10
            if abs(rounded - measuredHz) >= 0.5 {
                measuredHz = rounded
            }
        }
    }
    #endif
}
