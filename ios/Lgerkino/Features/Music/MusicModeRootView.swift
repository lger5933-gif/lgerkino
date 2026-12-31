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

    @Environment(\.scenePhase) private var scenePhase
    @State private var progress: CGFloat = 0
    @State private var travel: CGFloat = 800
    @State private var panelMounted = false

    @State private var pendingOpen = false
    @State private var clockConsumer = UUID()
    @Environment(\.kinoIsTabActive) private var tabActive
    private var playerVisible: Bool {
        tabActive && !panelCovered && !showingDrawer && !showingSettings && !showingShareCard
    }

    private func settlePlaylist(_ open: Bool) {
        // Mount at the hidden endpoint before a button-triggered animation.
        if open && !panelMounted {
            pendingOpen = true
            panelMounted = true
            return
        }
        pendingOpen = false
        if !open { panelCovered = false }
        let target: CGFloat = open ? 1 : 0
        if progress == target {
            panelMounted = open
            panelCovered = open
        }
        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
            progress = target
            activeSpace = open ? .playlist : .player
        }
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

    private var playerPalette: MusicCanvasPalette {
        store.config.isFullScreenDynamicCoverEnabled ? MusicCanvasPalette(isDark: true) : palette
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
                onOpenPlaylist: { settlePlaylist(true) },
                onPlaylistDrag: { distance, predicted in
                    guard activeSpace == .player else { return }
                    if let predicted {
                        settlePlaylist(MusicPanelGesture.commits(distance, predicted, travel))
                    } else if !reduceMotion && (distance > 0 || panelMounted) {
                        panelMounted = true
                        progress = MusicPanelGesture.progress(distance, travel)
                    }
                },
                onOpenDiscover: {
                    withAnimation(KinoMotion.resolve(KinoTheme.Motion.reveal, reduceMotion: reduceMotion)) {
                        activeSpace = .discover
                    }
                }
            )
            .modifier(KinoArtworkMotionPolicy(visible: playerVisible))
            .onAppear { coordinator.setClockConsumer(clockConsumer, active: playerVisible) }
            .onChange(of: playerVisible) { coordinator.setClockConsumer(clockConsumer, active: $0) }
            .onDisappear { coordinator.setClockConsumer(clockConsumer, active: false) }
            .overlay(alignment: .trailing) {
                Color.clear
                    .frame(width: 34)
                    .allowsHitTesting(progress == 0 && !panelMounted)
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

            .accessibilityHidden(activeSpace != .player || progress > 0)
            .allowsHitTesting(activeSpace == .player && !panelCovered)

            // Space 2: Swipe-Up Tactile Vinyl Playlist Space
            if panelMounted {
                MusicLibraryView(
                    coordinator: coordinator,
                    palette: palette,
                    onDismissToPlayer: { settlePlaylist(false) }
                )
                .environment(\.colorScheme, palette.preferredColorScheme)
                .padding(.bottom, dockClearance)
                .background(palette.canvas.ignoresSafeArea())
                .modifier(KinoArtworkMotionPolicy(visible: panelCovered && activeSpace == .playlist))
                .offset(y: reduceMotion ? 0 : (1 - progress) * travel)
                .opacity(reduceMotion ? Double(progress) : 1)
                .allowsHitTesting(activeSpace == .playlist && panelCovered)
                .accessibilityHidden(activeSpace != .playlist || !panelCovered)
                .transition(.identity)
                .onAppear {
                    guard pendingOpen && activeSpace == .player else { return }
                    settlePlaylist(true)
                }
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
            GeometryReader { geo in
                let height = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
                Color.clear.onAppear { travel = max(1, height) }
                    .onChange(of: height) { travel = max(1, $0) }
            }
            CoverageObserver(progress: activeSpace == .discover ? 1 : progress) { endpoint in
                let target: CGFloat = activeSpace == .discover ? 1 : progress
                guard MusicPanelGesture.acceptsEndpoint(endpoint, target: target) else { return }
                if endpoint == 1 && activeSpace != .player { panelCovered = true }
                if endpoint == 0 && !pendingOpen { panelMounted = false }
            }
        }
        .onChange(of: reduceMotion) { _ in
            if activeSpace == .player && panelMounted { settlePlaylist(false) }
        }
        .onChange(of: activeSpace) { space in
            if space == .player { panelCovered = false }
            if space == .discover && reduceMotion { panelCovered = true }
        }
        // A disabled animation transaction can skip interpolated endpoint callbacks.
        .task(id: activeSpace) {
            let target = activeSpace
            do {
                try await Task.sleep(nanoseconds: 450_000_000)
            } catch { return }
            guard !Task.isCancelled, target == activeSpace else { return }
            if target != .player { panelCovered = true }
            if target == .player && progress == 0 && !pendingOpen { panelMounted = false }
        }
        .onChange(of: scenePhase) { phase in
            guard phase != .active else { return }
            pendingOpen = false
            panelMounted = activeSpace == .playlist
            progress = panelMounted ? 1 : 0
            panelCovered = activeSpace != .player
        }
        .modifier(
            StandaloneColorSchemeModifier(
                isStandalone: !isEmbeddedInTabShell,
                scheme: playerPalette.preferredColorScheme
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
                palette: playerPalette,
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
                    settlePlaylist(false)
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

private struct CoverageObserver: View, Animatable {
    var progress: CGFloat
    let covered: (CGFloat) -> Void

    var animatableData: CGFloat {
        get { progress }
        set {
            progress = newValue
            if newValue == 1 || newValue == 0 {
                let callback = covered
                DispatchQueue.main.async { callback(newValue) }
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

enum MusicPanelGesture {
    enum Axis: Equatable { case horizontal, vertical }

    static func acceptsEndpoint(_ endpoint: CGFloat, target: CGFloat) -> Bool {
        (target == 0 || target == 1) && endpoint == target
    }

    static func axis(_ x: CGFloat, _ y: CGFloat) -> Axis? {
        if abs(x) > abs(y) * 1.1 { return .horizontal }
        if abs(y) > abs(x) * 1.15 { return .vertical }
        return nil
    }

    static func commitsTrackSwipe(_ dx: CGFloat, _ dy: CGFloat, _ predictedX: CGFloat,
                                  distance: CGFloat, flick: CGFloat) -> Bool {
        guard abs(dx) > max(12, abs(dy)), dx * predictedX > 0,
              abs(predictedX) >= abs(dx) - 12 else { return false }
        return abs(dx) >= distance || abs(predictedX) >= flick
    }

    static func progress(_ distance: CGFloat, _ travel: CGFloat) -> CGFloat {
        min(1, max(0, distance / max(1, travel)))
    }

    static func commits(_ distance: CGFloat, _ predicted: CGFloat, _ travel: CGFloat) -> Bool {
        guard distance > 14, predicted >= distance - 12 else { return false }
        return progress(distance, travel) >= 1.0 / 3 || progress(predicted, travel) >= 0.52
    }
}
