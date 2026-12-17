import SwiftUI

// MARK: - Music Mode Root Container (Player-First + 3 Orthogonal Gesture Spaces)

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

    @State private var activeSpace: ActiveSpace = .player
    @State private var showingDrawer: Bool = false
    @State private var showingSettings: Bool = false
    @State private var showingShareCard: Bool = false

    private var palette: MusicCanvasPalette {
        MusicCanvasPalette.resolve(store.config.appearanceMode, appGlassTheme: appGlassTheme)
    }

    var body: some View {
        ZStack {
            palette.canvas.ignoresSafeArea()

            // Space 1: Unified Full-Screen Hand-Drawn Physical-Album Player (Default Entry)
            MusicPlayerView(
                coordinator: coordinator,
                palette: palette,
                onOpenDrawer: { showingDrawer = true },
                onOpenPlaylist: {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                        activeSpace = .playlist
                    }
                },
                onOpenDiscover: {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                        activeSpace = .discover
                    }
                }
            )
            .overlay(alignment: .trailing) {
                // Invisible right-edge strip to swipe left cleanly into Discover without colliding with center album swipe
                Color.clear
                    .frame(width: 24)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 20)
                            .onEnded { val in
                                if val.translation.width < -36 && abs(val.translation.height) < 80 {
                                    KinoHaptics.shared.selection()
                                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                                        activeSpace = .discover
                                    }
                                }
                            }
                    )
            }

            // Space 2: V2 Swipe-Up Tactile Vinyl Playlist Space (NO Local/Cloud tab)
            if activeSpace == .playlist {
                MusicLibraryView(
                    coordinator: coordinator,
                    palette: palette,
                    onDismissToPlayer: {
                        withAnimation(.spring(response: 0.40, dampingFraction: 0.86)) {
                            activeSpace = .player
                        }
                    }
                )
                .transition(.move(edge: .bottom))
                .zIndex(2)
            }

            // Space 3: Swipe-Left Discover Space
            if activeSpace == .discover {
                MusicDiscoverView(
                    coordinator: coordinator,
                    palette: palette,
                    onDismissToPlayer: {
                        withAnimation(.spring(response: 0.40, dampingFraction: 0.86)) {
                            activeSpace = .player
                        }
                    }
                )
                .transition(.move(edge: .trailing))
                .zIndex(3)
            }
        }
        .preferredColorScheme(palette.preferredColorScheme)
        .sheet(isPresented: $showingDrawer) {
            MusicToolDrawerView(
                coordinator: coordinator,
                palette: palette,
                onSwitchToCinema: {
                    container.enterCinemaMode()
                },
                onOpenDiscover: {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                        activeSpace = .discover
                    }
                },
                onOpenSettings: {
                    showingDrawer = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                        showingSettings = true
                    }
                },
                onOpenShareCard: {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                        showingShareCard = true
                    }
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
