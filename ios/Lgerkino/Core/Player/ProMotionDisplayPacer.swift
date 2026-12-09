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
    /// Resolves the actual `CAFrameRateRange` to drive on Apple ProMotion LTPO panels:
    /// - 120Hz divides 24fps (5x), 30fps (4x), and 60fps (2x) evenly with zero 3:2 pulldown judder.
    /// - Keeps interactive UI & playback gestures at real 120Hz when enabled and thermally safe.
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
            return ProMotionFrameRateSpec(minimum: 30, maximum: 60, preferred: 60)
        }

        if isPlaybackActive {
            // 60...120Hz preferred 120Hz: exact integer cadence for 24/30/60fps video + 120Hz HUD/danmu.
            return ProMotionFrameRateSpec(
                minimum: isInterpolating60FPS ? 60 : 60,
                maximum: 120,
                preferred: 120
            )
        }

        // Interactive browsing & scrolling on ProMotion iPhones: lock 80...120Hz (preferred 120Hz).
        return ProMotionFrameRateSpec(minimum: 80, maximum: 120, preferred: 120)
    }
}

// MARK: - Hardware ProMotion Display Pacer

/// Drives a lightweight `CADisplayLink` with real `CAFrameRateRange` requests so 120Hz ProMotion iPhones
/// genuinely refresh at 120Hz (for browsing, gestures, and 24/30/60fps integer-cadence playback) and
/// reports the actual measured VSync refresh rate rather than a static `maximumFramesPerSecond` label.
@MainActor
public final class ProMotionDisplayPacer: ObservableObject {
    public static let shared = ProMotionDisplayPacer()

    @Published public private(set) var hardwareMaxHz: Int = 60
    @Published public private(set) var requestedHz: Int = 60
    @Published public private(set) var measuredHz: Double = 60

    public private(set) var isEnabled: Bool = true
    public private(set) var isPlaybackActive: Bool = false
    public private(set) var isInterpolating60FPS: Bool = false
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
        reconcileDisplayLink()
    }

    private func reconcileDisplayLink() {
        #if canImport(UIKit)
        let screenMax = UIScreen.main.maximumFramesPerSecond
        hardwareMaxHz = screenMax

        let spec = ProMotionRatePolicy.resolveRange(
            screenMaxFPS: screenMax,
            proMotionEnabled: isEnabled,
            isPlaybackActive: isPlaybackActive,
            isInterpolating60FPS: isInterpolating60FPS,
            thermalState: ProcessInfo.processInfo.thermalState,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        requestedHz = Int(spec.preferred.rounded())

        // Only keep CADisplayLink running while app is foregrounded AND (120Hz ProMotion is requested or playback is active)
        let shouldRun = isAppActive && (spec.preferred > 60 || isPlaybackActive)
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
