import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

#if canImport(UIKit)
final class LgerkinoAppDelegate: NSObject, UIApplicationDelegate {
    @MainActor
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationManager.shared.supportedMask
    }
}
#endif

@main
struct LgerkinoApp: App {
    #if canImport(UIKit)
    @UIApplicationDelegateAdaptor(LgerkinoAppDelegate.self) private var appDelegate
    #endif
    @StateObject private var container = AppContainer()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            AdaptiveRootView()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
                .preferredColorScheme(.dark)
                .tint(KinoTheme.Palette.amber)
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .background {
                        container.handleBackgroundTransition()
                    }
                }
        }
    }
}
