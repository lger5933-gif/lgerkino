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
@MainActor
struct LgerkinoApp: App {
    #if canImport(UIKit)
    @UIApplicationDelegateAdaptor(LgerkinoAppDelegate.self) private var appDelegate
    #endif
    @StateObject private var launch = AppLaunch()

    var body: some Scene {
        WindowGroup {
            if let container = launch.container {
                LoadedRoot(container: container)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(KinoTheme.Palette.canvas.ignoresSafeArea())
                    .preferredColorScheme(launch.theme.colorScheme)
            }
        }
    }
}

// Shared across windows. Never publish an empty, writable store while loading.
@MainActor
private final class AppLaunch: ObservableObject {
    let theme = AppContainer.savedTheme(.standard)
    @Published private(set) var container: AppContainer?

    init() {
        let cinema = Task.detached(priority: .userInitiated) { LocalStore.readLaunchData() }
        let library = Task.detached(priority: .userInitiated) { MusicStore.readDocument() }
        let caches = Task.detached(priority: .userInitiated) {
            let directory = MusicStore.defaultFeedDirectory
            let checkpoints = PlaybackCheckpointStore()
            return (checkpoints, checkpoints.load(), MusicStore.loadCachedNeteasePlaylists(in: directory),
                    MusicStore.loadDiscoverSnapshot(in: directory))
        }
        Task { [weak self] in
            let (data, document, cached) = await (cinema.value, library.value, caches.value)
            guard let self else { return }
            let keychain = KeychainStore()
            let (checkpoints, checkpoint, playlists, feed) = cached
            let coordinator = MusicPlayerCoordinator(
                keychain: keychain, resolvedStore: MusicStore(document: document),
                checkpointStore: checkpoints, checkpoint: checkpoint, playlists: playlists, feed: feed
            )
            self.container = AppContainer(keychain: keychain, store: LocalStore(launch: data),
                                          musicCoordinator: coordinator)
        }
    }
}

private struct LoadedRoot: View {
    @ObservedObject var container: AppContainer
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        AdaptiveRootView(selection: container.tabSelection)
            .environmentObject(container)
            .environmentObject(container.bilibiliClient)
            .environmentObject(container.searchAggregator)
            .environmentObject(container.discoverService)
            .environment(\.kinoGlassTheme, container.glassTheme)
            .environment(\.kinoAccentPalette, container.accentPalette)
            .preferredColorScheme(container.glassTheme.colorScheme)
            .tint(container.accentPalette.bright)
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
