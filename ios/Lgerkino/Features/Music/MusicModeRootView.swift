import SwiftUI

// MARK: - Music Mode Root Container (Embeddable Inside `声乐` Tab or Standalone Music Mode)

struct MusicModeRootView: View {
    @EnvironmentObject private var container: AppContainer
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject var store: MusicStore
    @Environment(\.kinoGlassTheme) private var appGlassTheme

    init(coordinator: MusicPlayerCoordinator) {
        self.coordinator = coordinator
        self.store = coordinator.store
    }

    private enum ActiveSpace: Equatable {
        case player
        case playlist
        case discover
    }

    @State private var panelCovered = false
    @State private var activeSpace: ActiveSpace = .player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum DrawerDestination { case settings, share }
    @State private var pendingSheet: DrawerDestination?
    @State private var showingDrawer: Bool = false
    @State private var showingSettings: Bool = false
    @State private var showingShareCard: Bool = false

    /// Music mode runs strictly as its own isolated standalone software (never embedded under Cinema's dock).
    private var isEmbeddedInTabShell: Bool {
        false
    }

    private var palette: MusicCanvasPalette {
        MusicCanvasPalette.resolve(store.config.appearanceMode, appGlassTheme: appGlassTheme)
    }

    var body: some View {
        let dockClearance: CGFloat = isEmbeddedInTabShell ? 86 : 0

        ZStack {
            palette.canvas.ignoresSafeArea()

            // Space 1: Physical-Turntable Listening Room Player
            MusicPlayerView(
                coordinator: coordinator,
                palette: palette,
                bottomDockClearance: dockClearance,
                onOpenDrawer: { showingDrawer = true },
                onOpenPlaylist: {
                    withAnimation(KinoMotion.resolve(KinoTheme.Motion.reveal, reduceMotion: reduceMotion)) {
                        activeSpace = .playlist
                    }
                },
                onOpenDiscover: {
                    withAnimation(KinoMotion.resolve(KinoTheme.Motion.reveal, reduceMotion: reduceMotion)) {
                        activeSpace = .discover
                    }
                }
            )
            .modifier(KinoArtworkMotionPolicy(
                visible: !panelCovered && !showingDrawer && !showingSettings && !showingShareCard
            ))
            .overlay(alignment: .trailing) {
                Color.clear
                    .frame(width: 34)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 16)
                            .onEnded { val in
                                if val.translation.width < -32 && abs(val.translation.height) < 90 {
                                    KinoHaptics.shared.selection()
                                    withAnimation(KinoMotion.resolve(KinoTheme.Motion.reveal, reduceMotion: reduceMotion)) {
                                        activeSpace = .discover
                                    }
                                }
                            }
                    )
            }

            .accessibilityHidden(activeSpace != .player)
            .allowsHitTesting(activeSpace == .player)

            // Space 2: Swipe-Up Tactile Vinyl Playlist Space
            if activeSpace == .playlist {
                MusicLibraryView(
                    coordinator: coordinator,
                    palette: palette,
                    onDismissToPlayer: {
                        withAnimation(KinoMotion.resolve(KinoTheme.Motion.reveal, reduceMotion: reduceMotion)) {
                            activeSpace = .player
                        }
                    }
                )
                .environment(\.colorScheme, palette.preferredColorScheme)
                .padding(.bottom, dockClearance)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                .zIndex(2)
            }

            // Space 3: Swipe-Left Discover Space
            if activeSpace == .discover {
                MusicDiscoverView(
                    coordinator: coordinator,
                    palette: palette,
                    onDismissToPlayer: {
                        withAnimation(KinoMotion.resolve(KinoTheme.Motion.reveal, reduceMotion: reduceMotion)) {
                            activeSpace = .player
                        }
                    }
                )
                .environment(\.colorScheme, palette.preferredColorScheme)
                .padding(.bottom, dockClearance)
                .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                .zIndex(3)
            }
        }
        .background {
            CoverageObserver(progress: activeSpace == .player ? 0 : 1) {
                if activeSpace != .player { panelCovered = true }
            }
        }
        .onChange(of: activeSpace) { space in
            if space == .player || reduceMotion { panelCovered = space != .player }
        }
        .modifier(
            StandaloneColorSchemeModifier(
                isStandalone: !isEmbeddedInTabShell,
                scheme: store.config.isFullScreenDynamicCoverEnabled
                    ? .dark
                    : palette.preferredColorScheme
            )
        )
        .sheet(isPresented: $showingDrawer, onDismiss: {
            // Wait for UIKit to finish dismissing, including interactive and reduced-motion transitions.
            switch pendingSheet {
            case .settings: showingSettings = true
            case .share: showingShareCard = true
            case nil: break
            }
            pendingSheet = nil
        }) {
            MusicToolDrawerView(
                coordinator: coordinator,
                palette: palette,
                onSwitchToCinema: {
                    container.enterCinemaMode()
                },
                onOpenDiscover: {
                    withAnimation(KinoMotion.resolve(KinoTheme.Motion.reveal, reduceMotion: reduceMotion)) {
                        activeSpace = .discover
                    }
                },
                onOpenSettings: {
                    pendingSheet = .settings
                    showingDrawer = false
                },
                onOpenShareCard: {
                    pendingSheet = .share
                    showingDrawer = false
                },
                onDismiss: { showingDrawer = false }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.hidden)
        }
        .sheet(isPresented: $showingSettings) {
            MusicSettingsSheet(
                coordinator: coordinator,
                palette: palette,
                onPlayLocalOrCloudTrack: {
                    activeSpace = .player
                }
            )
            .environmentObject(container)
        }
        .sheet(isPresented: $showingShareCard) {
            MusicLyricShareSheet(coordinator: coordinator)
        }
        .task {
            await coordinator.ensureStarterQueueIfEmpty()
        }
    }
}

/// Only overrides parent color scheme when launched in standalone Music mode so embedded tab mode respects the app theme.
private struct CoverageObserver: View, Animatable {
    var progress: CGFloat
    let covered: () -> Void

    var animatableData: CGFloat {
        get { progress }
        set {
            progress = newValue
            if newValue == 1 {
                DispatchQueue.main.async(execute: covered)
            }
        }
    }

    var body: some View { Color.clear.allowsHitTesting(false) }
}

private struct StandaloneColorSchemeModifier: ViewModifier {
    let isStandalone: Bool
    let scheme: ColorScheme

    func body(content: Content) -> some View {
        if isStandalone {
            content.preferredColorScheme(scheme)
        } else {
            content
        }
    }
}
