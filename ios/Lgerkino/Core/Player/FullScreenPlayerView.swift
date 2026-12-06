import SwiftUI

/// Full-screen cinema playback experience combining:
/// - Dual-engine video surface (`KSPlayer` / `AVPlayer`) with aspect/crop geometry
/// - 120Hz iPhone / 60Hz iPad adaptive `CADisplayLink` danmu overlay
/// - Zero-conflict UIKit gesture layer
/// - Minimalist Obsidian + Warm Amber glass HUD with auto-hide timer
/// - Phase 2 live watch-history persistence, per-show speed memory, and lazy CatVod/T4 episode resolution
public struct FullScreenPlayerView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    public let request: PlaybackMediaRequest

    @StateObject private var coordinator = PlayerCoordinator()
    @StateObject private var danmuEngine = DanmuEngine()
    @StateObject private var castManager = CastManager()

    @State private var isHUDVisible: Bool = true
    @State private var isScreenLocked: Bool = false
    @State private var showTelemetryOverlay: Bool = false
    @State private var autoHideTask: Task<Void, Never>?
    @State private var danmuMatchTask: Task<Void, Never>?

    public init(request: PlaybackMediaRequest) {
        self.request = request
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                // 1. Video Surface with Aspect / Cinema Auto-Crop Geometry
                #if canImport(UIKit)
                PlayerVideoSurfaceView(coordinator: coordinator)
                    .frame(
                        width: videoFrameSize(in: geo.size).width,
                        height: videoFrameSize(in: geo.size).height
                    )
                    .scaleEffect(coordinator.aspectMode == .autoCrop ? 1.14 : 1.0)
                    .clipped()
                    .animation(KinoTheme.Motion.standard, value: coordinator.aspectMode)
                #endif

                // 2. Hardware-Adaptive 120Hz/60Hz Danmu Canvas
                #if canImport(UIKit)
                DanmuRendererView(
                    engine: danmuEngine,
                    currentTime: coordinator.currentTime,
                    isPlaying: coordinator.isPlaying
                )
                .ignoresSafeArea()
                #endif

                // 3. Zero-Conflict Gesture Overlay
                PlayerGestureOverlayView(
                    coordinator: coordinator,
                    isHUDVisible: $isHUDVisible,
                    isScreenLocked: $isScreenLocked,
                    onUserInteraction: { scheduleAutoHide() }
                )
                .ignoresSafeArea()

                // 4. Minimalist Obsidian + Warm Amber Glass HUD
                PlayerHUDView(
                    coordinator: coordinator,
                    danmuEngine: danmuEngine,
                    castManager: castManager,
                    liveDanmuService: container.liveDanmuService,
                    isHUDVisible: $isHUDVisible,
                    isScreenLocked: $isScreenLocked,
                    showTelemetryOverlay: $showTelemetryOverlay,
                    onClose: {
                        container.liveDanmuService.disconnect()
                        coordinator.shutdown()
                        OrientationManager.shared.exitPlayerOrientation()
                        dismiss()
                    },
                    onInteraction: { scheduleAutoHide() }
                )
            }
        }
        .statusBarHidden(!isHUDVisible)
        .persistentSystemOverlays(isHUDVisible ? .automatic : .hidden)
        .onAppear {
            OrientationManager.shared.enterPlayerOrientation()
            configureCoordinatorBindings()
            danmuEngine.settings = container.store.danmuSettings
            coordinator.load(request: request)
            triggerDanmuForRequest(request)
            scheduleAutoHide()
        }
        .onDisappear {
            autoHideTask?.cancel()
            danmuMatchTask?.cancel()
            container.liveDanmuService.disconnect()
            castManager.stopDiscovery()
            coordinator.shutdown()
            OrientationManager.shared.exitPlayerOrientation()
        }
    }

    private func configureCoordinatorBindings() {
        coordinator.autoEnterPiP = container.autoEnterPiP
        coordinator.preferredHoldSpeed = Float(container.preferredHoldSpeed)
        coordinator.autoPlayNextEpisode = container.autoPlayNextEpisode
        container.liveDanmuService.attach(danmuEngine: danmuEngine)

        // Angel Live on-demand re-signed quality switcher (Douyu / Bilibili `refreshOnSelect`)
        coordinator.angelLiveQualityResolver = { [weak container] pluginKey, roomId, userId, route, quality in
            guard let container else { return [route] }
            let rate = quality.requestContext?["rate"]
            return try await container.angelLiveManager.getPlayback(
                pluginKey: pluginKey,
                roomId: roomId,
                userId: userId,
                cdn: route.requestContext?["cdn"] ?? route.cdn,
                rate: rate,
                qn: quality.qn > 0 ? quality.qn : nil
            )
        }

        // Persist VOD watch history checkpoint to LocalStore (compatible with desktop cinema-store.json)
        coordinator.onProgressCheckpoint = { [weak container] position, duration, rate, req in
            guard let container, let ctx = req.vodContext else { return }
            let epTitle = req.episodes.indices.contains(req.currentEpisodeIndex)
                ? req.episodes[req.currentEpisodeIndex].title
                : (req.subtitle ?? "正片")
            let item = WatchHistoryItem(
                id: ctx.showId,
                siteId: ctx.siteId,
                siteName: ctx.siteName,
                vodId: ctx.vodId,
                vodName: ctx.vodName,
                vodPic: ctx.vodPic,
                vodRemarks: ctx.vodRemarks,
                routeName: ctx.routeName,
                routeIndex: ctx.routeIndex,
                episodeName: epTitle,
                episodeIndex: req.currentEpisodeIndex,
                position: max(0, position),
                duration: max(duration, position),
                speed: Double(rate),
                updatedAt: Date().timeIntervalSince1970 * 1000
            )
            container.store.upsertHistory(item, immediate: false)
        }

        // Persist per-show remembered speed when user adjusts playback rate
        coordinator.onRateChanged = { [weak container] rate, req in
            guard let container,
                  container.rememberSpeedAcrossEpisodes,
                  let ctx = req.vodContext else { return }
            var memory = container.store.showMemory(for: ctx.showId)
            memory.preferredSpeed = Double(rate)
            container.store.updateShowMemory(memory)
        }

        // Re-match Dandanplay danmu when switching episodes inside HUD / auto-next
        coordinator.onEpisodeChanged = { nextReq in
            triggerDanmuForRequest(nextReq)
        }

        // Lazy CatVod / T4 episode URL resolution for in-player episode switching & auto-next
        if let ctx = request.vodContext {
            coordinator.episodeResolver = { [weak container] episode in
                guard let container,
                      let token = episode.rawPlayToken,
                      let site = container.store.site(for: ctx.siteId) else {
                    return (episode.url, episode.headers)
                }
                let resolved = try await container.tvboxClient.resolvePlayURL(
                    site: site,
                    flag: ctx.routeName,
                    rawEpisodeURL: token
                )
                guard let url = URL(string: resolved.url), !resolved.url.isEmpty else {
                    throw TVBoxClientError.playURLNotFound
                }
                return (url, resolved.headers ?? [:])
            }
        }
    }

    private func triggerDanmuForRequest(_ req: PlaybackMediaRequest) {
        danmuMatchTask?.cancel()
        if let liveCtx = req.liveContext {
            danmuEngine.clear()
            switch liveCtx {
            case .angelLive(let pluginKey, let platform, let platformName, let roomId, let userId, _, _, _, _):
                let target = AngelLiveDanmuTarget(
                    pluginKey: pluginKey,
                    platform: platform,
                    platformName: platformName,
                    roomId: roomId,
                    userId: userId
                )
                danmuMatchTask = Task {
                    await container.liveDanmuService.connect(target: target)
                }
            case .iptv:
                container.liveDanmuService.setUnsupported()
            }
        } else if let ctx = req.vodContext {
            container.liveDanmuService.disconnect()
            danmuEngine.clear()
            danmuMatchTask = Task {
                await danmuEngine.autoMatchVodDanmu(
                    keyword: ctx.vodName,
                    episodeNumber: req.currentEpisodeIndex + 1
                )
            }
        } else if req.danmuKeyword != nil {
            container.liveDanmuService.disconnect()
            danmuEngine.loadDemoStressDanmu(duration: 600, count: 360)
        } else {
            container.liveDanmuService.disconnect()
        }
    }

    private func videoFrameSize(in containerSize: CGSize) -> CGSize {
        if let ratio = coordinator.aspectMode.targetAspectRatio {
            let maxW = containerSize.width
            let maxH = containerSize.height
            let fitWidth = min(maxW, maxH * ratio)
            let fitHeight = fitWidth / ratio
            return CGSize(width: fitWidth, height: fitHeight)
        }
        return containerSize
    }

    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        guard isHUDVisible else { return }
        autoHideTask = Task {
            try? await Task.sleep(nanoseconds: 4_200_000_000)
            guard !Task.isCancelled else { return }
            if coordinator.isPlaying {
                withAnimation(KinoTheme.Motion.standard) {
                    isHUDVisible = false
                }
            }
        }
    }
}
