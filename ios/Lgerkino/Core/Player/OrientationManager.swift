import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Coordinates iPhone/iPad interface orientation requests cleanly on iOS 16+.
@MainActor
public final class OrientationManager: ObservableObject {
    public static let shared = OrientationManager()

    @Published public var isLandscapeLocked: Bool = false

    #if canImport(UIKit)
    public var supportedMask: UIInterfaceOrientationMask = .allButUpsideDown
    #endif

    private init() {}

    public func toggleLandscapeLock() {
        toggleOrientation(currentlyLandscape: isLandscapeLocked)
    }

    public func toggleOrientation(currentlyLandscape: Bool) {
        let targetLandscape = !currentlyLandscape
        isLandscapeLocked = targetLandscape
        #if canImport(UIKit)
        if targetLandscape {
            requestOrientation(.landscapeRight)
        } else {
            supportedMask = UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
            requestOrientation(.portrait)
        }
        #endif
    }

    public func enterPlayerOrientation() {
        #if canImport(UIKit)
        supportedMask = UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
        #endif
    }

    public func exitPlayerOrientation() {
        isLandscapeLocked = false
        #if canImport(UIKit)
        if UIDevice.current.userInterfaceIdiom == .phone {
            supportedMask = .portrait
            requestOrientation(.portrait)
            // Restore flexible orientations after snapping back cleanly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self.supportedMask = .allButUpsideDown
            }
        }
        #endif
    }

    #if canImport(UIKit)
    public func requestOrientation(_ mask: UIInterfaceOrientationMask) {
        supportedMask = mask
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
        else { return }

        let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
        scene.requestGeometryUpdate(preferences) { _ in }
        scene.windows.first(where: \.isKeyWindow)?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
    #endif
}
