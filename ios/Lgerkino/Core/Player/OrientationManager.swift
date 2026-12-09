import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Coordinates iPhone/iPad interface orientation requests cleanly on iOS 16+.
@MainActor
public final class OrientationManager: ObservableObject {
    public static let shared = OrientationManager()

    @Published public var isLandscapeLocked: Bool = false
    @Published public private(set) var isInPlayer: Bool = false

    #if canImport(UIKit)
    public private(set) var supportedMask: UIInterfaceOrientationMask

    public static func defaultAppMask(isPad: Bool) -> UIInterfaceOrientationMask {
        isPad ? .all : .portrait
    }

    public static func playerFlexibleMask(isPad: Bool) -> UIInterfaceOrientationMask {
        isPad ? .all : .allButUpsideDown
    }

    public static var currentDefaultAppMask: UIInterfaceOrientationMask {
        defaultAppMask(isPad: UIDevice.current.userInterfaceIdiom == .pad)
    }

    public static var currentPlayerFlexibleMask: UIInterfaceOrientationMask {
        playerFlexibleMask(isPad: UIDevice.current.userInterfaceIdiom == .pad)
    }
    #endif

    private init() {
        #if canImport(UIKit)
        self.supportedMask = Self.currentDefaultAppMask
        #endif
    }

    public var isPhoneCurrentlyLandscape: Bool {
        #if canImport(UIKit)
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
        return activeWindowScene?.interfaceOrientation.isLandscape ?? false
        #else
        return false
        #endif
    }

    public func toggleLandscapeLock() {
        toggleOrientation(currentlyLandscape: isLandscapeLocked)
    }

    public func toggleOrientation(currentlyLandscape: Bool) {
        let targetLandscape = !currentlyLandscape
        isLandscapeLocked = targetLandscape
        #if canImport(UIKit)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        if targetLandscape {
            let targetMask: UIInterfaceOrientationMask = isPad ? .all : .landscape
            applyOrientation(supportedMask: targetMask, preferredOrientation: .landscapeRight)
        } else {
            let targetMask = Self.playerFlexibleMask(isPad: isPad)
            applyOrientation(supportedMask: targetMask, preferredOrientation: .portrait)
        }
        #endif
    }

    public func enterPlayerOrientation() {
        isInPlayer = true
        isLandscapeLocked = false
        #if canImport(UIKit)
        let targetMask = Self.currentPlayerFlexibleMask
        if supportedMask != targetMask {
            supportedMask = targetMask
            notifySupportedOrientationsChanged()
        }
        #endif
    }

    /// Idempotently restores app-level orientation upon leaving the fullscreen player.
    /// On iPhone, returns cleanly to `.portrait` without re-unlocking `.allButUpsideDown`
    /// on a delayed timer, preventing post-dismiss orientation bounce loops.
    public func exitPlayerOrientation() {
        #if canImport(UIKit)
        let targetMask = Self.currentDefaultAppMask
        guard isInPlayer || isLandscapeLocked || supportedMask != targetMask else {
            return
        }
        #else
        guard isInPlayer || isLandscapeLocked else {
            return
        }
        #endif

        isInPlayer = false
        isLandscapeLocked = false

        #if canImport(UIKit)
        supportedMask = targetMask
        if UIDevice.current.userInterfaceIdiom == .pad {
            notifySupportedOrientationsChanged()
        } else {
            guard let scene = activeWindowScene else {
                notifySupportedOrientationsChanged()
                return
            }
            notifySupportedOrientationsChanged(in: scene)
            if scene.interfaceOrientation != .portrait {
                let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: .portrait)
                scene.requestGeometryUpdate(preferences) { _ in }
            }
        }
        #endif
    }

    #if canImport(UIKit)
    public func requestOrientation(_ mask: UIInterfaceOrientationMask) {
        applyOrientation(supportedMask: mask, preferredOrientation: mask)
    }

    private func applyOrientation(
        supportedMask newMask: UIInterfaceOrientationMask,
        preferredOrientation: UIInterfaceOrientationMask
    ) {
        supportedMask = newMask
        guard let scene = activeWindowScene else {
            notifySupportedOrientationsChanged()
            return
        }
        notifySupportedOrientationsChanged(in: scene)
        let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: preferredOrientation)
        scene.requestGeometryUpdate(preferences) { _ in }
    }

    private var activeWindowScene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
    }

    private func notifySupportedOrientationsChanged(in scene: UIWindowScene? = nil) {
        let scenes: [UIWindowScene]
        if let scene {
            scenes = [scene]
        } else {
            scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        }
        for windowScene in scenes {
            for window in windowScene.windows {
                var currentVC = window.rootViewController
                while let vc = currentVC {
                    vc.setNeedsUpdateOfSupportedInterfaceOrientations()
                    currentVC = vc.presentedViewController
                }
            }
        }
    }
    #endif
}
