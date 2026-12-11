import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

#if canImport(UIKit)
final class LgerkinoAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Eliminate iOS UIScrollView's ~150ms touch delay so every button inside ScrollViews reacts instantaneously
        UIScrollView.appearance().delaysContentTouches = false
        return true
    }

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

    init() {
        #if canImport(UIKit)
        UIScrollView.appearance().delaysContentTouches = false
        #endif
    }

    var body: some Scene {
        WindowGroup {
            AdaptiveRootView()
                .environmentObject(container)
                .environmentObject(container.bilibiliClient)
                .environmentObject(container.searchAggregator)
                .environment(\.kinoGlassTheme, container.glassTheme)
                .environment(\.kinoAccentPalette, container.accentPalette)
                .preferredColorScheme(container.glassTheme.colorScheme)
                .tint(KinoTheme.Palette.accent(for: container.accentPalette))
                .onAppear {
                    ProMotionDisplayPacer.shared.setEnabled(container.proMotion120HzEnabled)
                    ProMotionDisplayPacer.shared.setAppActive(true)
                }
                .onChange(of: scenePhase) { newPhase in
                    ProMotionDisplayPacer.shared.setAppActive(newPhase == .active)
                    if newPhase == .background {
                        container.handleBackgroundTransition()
                    }
                }
        }
    }
}
