import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Centralized, low-latency haptic feedback engine tuned for restrained tactile responses.
@MainActor
public final class KinoHaptics {
    public static let shared = KinoHaptics()

    /// Controlled by user preferences in `AppContainer`.
    public var isEnabled: Bool = true
    private var lastTriggerTime: TimeInterval = 0
    private let throttleInterval: TimeInterval = 0.08

    #if canImport(UIKit)
    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let softImpact = UIImpactFeedbackGenerator(style: .soft)
    private let rigidImpact = UIImpactFeedbackGenerator(style: .rigid)
    private let selectionGenerator = UISelectionFeedbackGenerator()
    private let notificationGenerator = UINotificationFeedbackGenerator()
    #endif

    private init() {}

    private func shouldEmit(bypassThrottle: Bool = false) -> Bool {
        guard isEnabled else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if !bypassThrottle && (now - lastTriggerTime) < throttleInterval {
            return false
        }
        lastTriggerTime = now
        return true
    }

    public func prepare() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        lightImpact.prepare()
        selectionGenerator.prepare()
        #endif
    }

    /// Subtle click for tabs, filter pills, and segmented controls.
    public func selection() {
        guard shouldEmit() else { return }
        #if canImport(UIKit)
        selectionGenerator.selectionChanged()
        selectionGenerator.prepare()
        #endif
    }

    /// Crisp tactile feedback for primary button presses and card actions.
    public func tap() {
        guard shouldEmit() else { return }
        #if canImport(UIKit)
        lightImpact.impactOccurred(intensity: 0.72)
        lightImpact.prepare()
        #endif
    }

    /// Soft cushion feedback for secondary interactions or pull-refresh thresholds.
    public func soft() {
        guard shouldEmit() else { return }
        #if canImport(UIKit)
        softImpact.impactOccurred(intensity: 0.65)
        #endif
    }

    /// Pronounced industrial click (e.g. entering 2.0x hold-speed or locking screen).
    public func lockEngage() {
        guard shouldEmit(bypassThrottle: true) else { return }
        #if canImport(UIKit)
        rigidImpact.impactOccurred(intensity: 0.85)
        #endif
    }

    /// Medium confirmation pulse (long-press menus, key confirmations).
    public func confirm() {
        guard shouldEmit() else { return }
        #if canImport(UIKit)
        mediumImpact.impactOccurred(intensity: 0.8)
        #endif
    }

    public func success() {
        guard shouldEmit(bypassThrottle: true) else { return }
        #if canImport(UIKit)
        notificationGenerator.notificationOccurred(.success)
        #endif
    }

    public func warning() {
        guard shouldEmit(bypassThrottle: true) else { return }
        #if canImport(UIKit)
        notificationGenerator.notificationOccurred(.warning)
        #endif
    }

    public func error() {
        guard shouldEmit(bypassThrottle: true) else { return }
        #if canImport(UIKit)
        notificationGenerator.notificationOccurred(.error)
        #endif
    }
}
