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
        // NOTE: `UIScrollView.appearance().delaysContentTouches = false` was removed on purpose.
        // With it, every scroll that started on a card immediately triggered the button press-down
        // (scale animation + haptic via KinoPressButtonStyle) before UIKit cancelled it, which made
        // scrolling feel sticky/janky across all grids. Keep UIKit's default touch-delay behaviour.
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

    init() {}

    var body: some Scene {
        WindowGroup {
            AdaptiveRootView()
                .environmentObject(container)
                .environmentObject(container.bilibiliClient)
                .environmentObject(container.searchAggregator)
                .environmentObject(container.discoverService)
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
                    if newPhase == .inactive {
                        container.musicCoordinator.flushCheckpointNow()
                    } else if newPhase == .background {
                        container.handleBackgroundTransition()
                    }
                }
        }
    }
}
