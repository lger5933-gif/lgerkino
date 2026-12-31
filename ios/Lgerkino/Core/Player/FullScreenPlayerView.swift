import SwiftUI

/// Full-screen cinema playback experience combining:
/// - Dual-engine video surface (`KSPlayer` / `AVPlayer`) with aspect/crop geometry
/// - 120Hz iPhone / 60Hz iPad adaptive `CADisplayLink` danmu overlay
/// - Zero-conflict UIKit gesture layer
/// - Minimalist Obsidian + Warm Amber glass HUD with auto-hide timer
/// - Phase 2 live watch-history persistence, per-show speed memory, and lazy CatVod/T4 episode resolution
public struct FullScreenPlayerView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    public let request: PlaybackMediaRequest

    @StateObject private var coordinator = PlayerCoordinator()
    @StateObject private var danmuEngine = DanmuEngine()
    @StateObject private var castManager = CastManager()

    @State private var isHUDVisible: Bool = true
    @State private var isScreenLocked: Bool = false
    @State private var isTransientControlOpen: Bool = false
    @State private var autoHideTask: Task<Void, Never>?
    @State private var danmuMatchTask: Task<Void, Never>?
    @State private var closeTask: Task<Void, Never>?
    @State private var isClosing: Bool = false
    @State private var suspendedLiveDanmuInBackground: Bool = false
    @State private var biliActionPending = false

    public init(request: PlaybackMediaRequest) {
        self.request = request
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // 1. Edge-to-Edge Full-Bleed Video Surface + Danmu + Gestures (Ignores Safe Area so 16:9 / Fill is centered & uncropped!)
            GeometryReader { screenGeo in
                let targetSize = videoFrameSize(in: screenGeo.size)
                ZStack {
                    #if canImport(UIKit)
                    PlayerVideoSurfaceView(coordinator: coordinator)
                        .frame(width: targetSize.width, height: targetSize.height)
                        .scaleEffect(coordinator.aspectMode == .autoCrop ? 1.12 : 1.0)
                        .clipped()
                        .allowsHitTesting(false)
                        .animation(reduceMotion ? nil : KinoTheme.Motion.glide, value: coordinator.aspectMode)

                    VideoEnhancementSurfaceView(
                        controller: coordinator.videoEnhancer,
                        aspectMode: coordinator.aspectMode
                    )
                    .frame(width: targetSize.width, height: targetSize.height)
                    .scaleEffect(coordinator.aspectMode == .autoCrop ? 1.12 : 1.0)
                    .clipped()
                    .allowsHitTesting(false)
                    .animation(reduceMotion ? nil : KinoTheme.Motion.glide, value: coordinator.aspectMode)
                    #endif

                    // 2. Hardware-Adaptive 120Hz/60Hz Danmu Canvas (zero SwiftUI 5Hz redraws via live timeProvider)
                    #if canImport(UIKit)
                    DanmuRendererView(
                        engine: danmuEngine,
                        isPlaying: coordinator.isPlaying && !coordinator.isBuffering,
                        playbackRate: coordinator.effectiveRate,
                        timeline: coordinator.timelineState,
                        timeProvider: { [weak coordinator] in coordinator?.currentTime ?? 0 }
                    )
                    .frame(width: screenGeo.size.width, height: screenGeo.size.height)
                    #endif

                    // 2b. External / online / translated subtitles (driven by the isolated 5Hz timeline state)
                    TimelineSubtitleOverlayView(timeline: coordinator.timelineState)
                        .frame(width: screenGeo.size.width, height: screenGeo.size.height)
                        .allowsHitTesting(false)

                    // 3. Zero-Conflict Gesture Overlay + Pinch-to-Fill
                    PlayerGestureOverlayView(
                        coordinator: coordinator,
                        isHUDVisible: $isHUDVisible,
                        isScreenLocked: $isScreenLocked,
                        onUserInteraction: { scheduleAutoHide() },
                        onEdgeSwipeBack: { closePlayer() }
                    )
                    .frame(width: screenGeo.size.width, height: screenGeo.size.height)
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onEnded { scale in
                                guard !isScreenLocked else { return }
                                if scale > 1.15 && coordinator.aspectMode != .fill {
                                    KinoHaptics.shared.selection()
                                    coordinator.setAspectMode(.fill)
                                    scheduleAutoHide()
                                } else if scale < 0.88 && coordinator.aspectMode != .fit {
                                    KinoHaptics.shared.selection()
                                    coordinator.setAspectMode(.fit)
                                    scheduleAutoHide()
                                }
                            }
                    )
                }
                .frame(width: screenGeo.size.width, height: screenGeo.size.height)
            }
            .ignoresSafeArea()

            // 4. Safe-Area-Aware Ultra-Slim Obsidian + Warm Amber Glass HUD
            PlayerHUDView(
                coordinator: coordinator,
                danmuEngine: danmuEngine,
                castManager: castManager,
                liveDanmuService: container.liveDanmuService,
                isHUDVisible: $isHUDVisible,
                isScreenLocked: $isScreenLocked,
                isTransientControlOpen: $isTransientControlOpen,
                onClose: {
                    closePlayer()
                },
                onInteraction: { scheduleAutoHide() }
            )
            .zIndex(10)
        }
        .statusBarHidden(!isHUDVisible)
        .persistentSystemOverlays(isHUDVisible ? .automatic : .hidden)
        .onAppear {
            OrientationManager.shared.enterPlayerOrientation()
            configureCoordinatorBindings()
            danmuEngine.settings = container.store.danmuSettings
            coordinator.load(request: request)
            coordinator.isTelemetryActive = false
            triggerDanmuForRequest(request)
            scheduleAutoHide()
        }
        .onChange(of: container.videoEnhancementConfig) { updatedConfig in
            coordinator.applyEnhancementConfig(updatedConfig)
        }
        .onChange(of: danmuEngine.settings) { updatedSettings in
            if updatedSettings != container.store.danmuSettings {
                container.store.updateDanmuSettings(updatedSettings)
            }
        }
        .onChange(of: isTransientControlOpen) { open in
            if !open { scheduleAutoHide() }
        }
        .onReceive(coordinator.$currentRequest) { activeRequest in
            bindExternalSubtitles(to: activeRequest)
        }
        .onDisappear {
            SpeechSubtitleGenerator.shared.stop()
            closeTask?.cancel()
            autoHideTask?.cancel()
            danmuMatchTask?.cancel()
            container.liveDanmuService.disconnect()
            castManager.stopDiscovery()
            coordinator.shutdown()
            OrientationManager.shared.exitPlayerOrientation()
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                // Always recover interactive controls & clear any interrupted dismiss latch after returning from Home Screen / PiP.
                isClosing = false
                isTransientControlOpen = false
                if !isScreenLocked {
                    isHUDVisible = true
                    scheduleAutoHide()
                }
            }

            guard let activeReq = coordinator.currentRequest ?? Optional(request),
                  let liveCtx = activeReq.liveContext,
                  case .angelLive = liveCtx else {
                return
            }
            if newPhase == .background {
                // Disconnect live WebSocket + JS danmu parser in background/PiP to eliminate battery & thermal drain
                suspendedLiveDanmuInBackground = true
                container.liveDanmuService.disconnect()
            } else if newPhase == .active && suspendedLiveDanmuInBackground {
                suspendedLiveDanmuInBackground = false
                triggerDanmuForRequest(activeReq)
            }
        }
    }

    /// Keeps external subtitles tied to the playing episode; optionally re-matches when the show moves to the next episode.
    private func bindExternalSubtitles(to activeRequest: PlaybackMediaRequest?) {
        guard let activeRequest else { return }
        let manager = ExternalSubtitleManager.shared
        let keys = SubtitleQueryBuilder.keys(for: activeRequest)
        let speech = SpeechSubtitleGenerator.shared
        let speechWasOnOtherEpisode = (speech.isActive || speech.phase == .finished)
            && speech.activeMediaKey != nil
            && speech.activeMediaKey != keys.media
        let speechShow = speech.activeShowKey
        SubtitleSmartMatcher.shared.bind(mediaKey: keys.media)
        let result = manager.bind(mediaKey: keys.media, showKey: keys.show)
        let settings = SubtitleServiceSettings.shared

        if speechWasOnOtherEpisode {
            let continueSpeech = result.previousSource == .speech || speech.phase == .preparing
            speech.stop(resetPhase: true)
            if continueSpeech, speechShow == keys.show, settings.speechContinueNextEpisode, !activeRequest.isLive, !manager.hasSubtitle {
                let requestID = activeRequest.id
                let loadRevision = manager.loadRevision
                let title = SubtitleQueryBuilder.query(from: activeRequest).title
                Task { @MainActor in
                    // Give the coordinator a moment to rebuild its FFmpeg options for the new episode.
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard manager.acceptsLoad(loadRevision, mediaKey: keys.media), !speech.isActive,
                          let current = coordinator.currentRequest, current.id == requestID,
                          SubtitleQueryBuilder.keys(for: current).media == keys.media,
                          let source = coordinator.speechAudioSource else { return }
                    speech.start(source: source, mediaKey: keys.media, showKey: keys.show, title: title)
                }
            }
            if continueSpeech { return }
        } else if speech.activeMediaKey != nil && speech.activeMediaKey != keys.media {
            speech.stop(resetPhase: true)
        }
        guard result.cleared,
              result.sameShow,
              result.previousSource == .online,
              settings.autoMatchNextEpisode,
              !activeRequest.isLive else { return }
        SubtitleSmartMatcher.shared.autoMatch(
            SubtitleQueryBuilder.query(from: activeRequest),
            mediaKey: keys.media,
            showKey: keys.show,
            manager: manager,
            settings: settings
        )
    }

    private func configureCoordinatorBindings() {
        coordinator.autoEnterPiP = container.autoEnterPiP
        coordinator.preferredHoldSpeed = Float(container.preferredHoldSpeed)
        coordinator.autoPlayNextEpisode = container.autoPlayNextEpisode
        coordinator.applyEnhancementConfig(container.videoEnhancementConfig)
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

        // Bilibili DASH/HLS quality/audio switcher (re-registers local fMP4 HLS proxy session and resumes cleanly)
        coordinator.bilibiliQualityResolver = { [weak container] biliCtx, qn, audioId in
            guard let container else { throw BilibiliError.emptyPlayStream }
            let bundle = try await container.bilibiliClient.resolvePlayback(
                aid: biliCtx.aid,
                bvid: biliCtx.bvid,
                cid: biliCtx.cid,
                epId: biliCtx.epId,
                isBangumi: biliCtx.isBangumi,
                preferredQn: qn,
                preferredAudioId: audioId ?? biliCtx.activeAudioId
            )
            guard let url = bundle.playbackURL else {
                throw BilibiliError.emptyPlayStream
            }
            let updatedCtx = BiliPlaybackContext(
                aid: bundle.aid,
                bvid: bundle.bvid,
                cid: bundle.cid,
                epId: bundle.epId,
                isBangumi: biliCtx.isBangumi,
                durationSeconds: bundle.durationSeconds,
                qualityOptions: bundle.qualityOptions,
                activeQn: bundle.activeQn,
                audioOptions: bundle.audioStreams,
                activeAudioId: bundle.activeAudioId,
                isDASH: bundle.hlsProxyURL != nil || bundle.stagedMPDURL != nil
            )
            return (url, bundle.headers, updatedCtx, bundle.recommendedEngine)
        }

        // Bilibili compatibility direct MP4 fallback when DASH/HLS fails on edge-case streams
        coordinator.bilibiliFallbackResolver = { [weak container] biliCtx in
            guard let container else { throw BilibiliError.emptyPlayStream }
            return try await container.bilibiliClient.resolveDirectMP4Playback(
                bvid: biliCtx.bvid,
                cid: biliCtx.cid,
                epId: biliCtx.epId,
                isBangumi: biliCtx.isBangumi,
                preferredQn: min(biliCtx.activeQn, 80)
            )
        }

        // Bilibili in-player HUD interactions (like / coin / fav / triple)
        coordinator.bilibiliInteractionHandler = { [weak container] biliCtx, action in
            guard let container else { throw BilibiliError.loginRequired }
            guard !biliActionPending else { return "操作处理中" }
            biliActionPending = true
            defer { biliActionPending = false }
            var state = BiliUserActionState()
            if action == "like" || action == "fav" {
                state = try await container.bilibiliClient.checkedToggleState(
                    aid: biliCtx.aid, bvid: biliCtx.bvid, favorite: action == "fav")
                guard coordinator.currentRequest?.bilibiliContext?.aid == biliCtx.aid else { throw CancellationError() }
            }
            switch action {
            case "like":
                let liked = try await container.bilibiliClient.toggleLike(bvid: biliCtx.bvid, currentlyLiked: state.liked)
                KinoHaptics.shared.tap()
                return liked ? "已点赞" : "已取消点赞"
            case "coin":
                try await container.bilibiliClient.giveCoin(bvid: biliCtx.bvid, count: 1)
                KinoHaptics.shared.confirm()
                return "投币成功 (+1)"
            case "fav":
                let faved = try await container.bilibiliClient.toggleDefaultFavorite(aid: biliCtx.aid, currentlyFavorited: state.favorited)
                KinoHaptics.shared.tap()
                return faved ? "已加入默认收藏夹" : "已取消收藏"
            case "triple":
                _ = try await container.bilibiliClient.performTripleCombo(bvid: biliCtx.bvid)
                KinoHaptics.shared.success()
                return "一键三连成功！"
            default:
                return ""
            }
        }

        // Persist VOD watch history checkpoint to LocalStore & report Bilibili cloud watch progress
        coordinator.onProgressCheckpoint = { [weak container] position, duration, rate, req in
            guard let container else { return }
            if let biliCtx = req.bilibiliContext {
                Task {
                    await container.bilibiliClient.reportWatchProgress(
                        aid: biliCtx.aid,
                        cid: biliCtx.cid,
                        progressSeconds: Int(max(0, position))
                    )
                }
            }
            guard let ctx = req.vodContext else { return }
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

        // Lazy episode URL resolution for VOD CatVod/T4 AND Bilibili 分P/合集/番剧选集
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
                guard let url = TVBoxClient.playableURL(from: resolved.url, site: site),
                      !resolved.url.isEmpty else {
                    throw TVBoxClientError.playURLNotFound
                }
                return (url, resolved.headers ?? [:])
            }
        } else if request.bilibiliContext != nil {
            coordinator.bilibiliEpisodeResolver = { [weak container] episode in
                guard let container,
                      let token = episode.rawPlayToken,
                      token.hasPrefix("bili::") else {
                    throw BilibiliError.emptyPlayStream
                }
                let parts = token.components(separatedBy: "::")
                guard parts.count >= 7 else { throw BilibiliError.emptyPlayStream }
                let isBangumi = parts[1] == "pgc"
                let aid = Int64(parts[2]) ?? 0
                let bvid = parts[3]
                let cid = Int64(parts[4]) ?? 0
                let epIdVal = Int64(parts[5]) ?? 0
                let qn = Int(parts[6]) ?? 120
                let bundle = try await container.bilibiliClient.resolvePlayback(
                    aid: aid,
                    bvid: bvid,
                    cid: cid,
                    epId: epIdVal > 0 ? epIdVal : nil,
                    isBangumi: isBangumi,
                    preferredQn: qn
                )
                guard let url = bundle.playbackURL else {
                    throw BilibiliError.emptyPlayStream
                }
                let updatedCtx = BiliPlaybackContext(
                    aid: aid,
                    bvid: bvid,
                    cid: cid,
                    epId: epIdVal > 0 ? epIdVal : nil,
                    isBangumi: isBangumi,
                    durationSeconds: bundle.durationSeconds,
                    qualityOptions: bundle.qualityOptions,
                    activeQn: bundle.activeQn,
                    audioOptions: bundle.audioStreams,
                    activeAudioId: bundle.activeAudioId,
                    isDASH: bundle.hlsProxyURL != nil || bundle.stagedMPDURL != nil
                )
                return (url, bundle.headers, updatedCtx, bundle.recommendedEngine)
            }
            coordinator.episodeResolver = { [weak container] episode in
                guard let container,
                      let token = episode.rawPlayToken,
                      token.hasPrefix("bili::") else {
                    return (episode.url, episode.headers)
                }
                let parts = token.components(separatedBy: "::")
                guard parts.count >= 7 else { return (episode.url, episode.headers) }
                let isBangumi = parts[1] == "pgc"
                let aid = Int64(parts[2]) ?? 0
                let bvid = parts[3]
                let cid = Int64(parts[4]) ?? 0
                let epIdVal = Int64(parts[5]) ?? 0
                let qn = Int(parts[6]) ?? 120
                let bundle = try await container.bilibiliClient.resolvePlayback(
                    aid: aid,
                    bvid: bvid,
                    cid: cid,
                    epId: epIdVal > 0 ? epIdVal : nil,
                    isBangumi: isBangumi,
                    preferredQn: qn
                )
                guard let url = bundle.playbackURL else {
                    throw BilibiliError.emptyPlayStream
                }
                return (url, bundle.headers)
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
        } else if req.url.isFileURL && req.id.hasPrefix("offline-") {
            container.liveDanmuService.disconnect()
            danmuEngine.clear()
            let manager = OfflineDownloadManager.shared
            if let record = manager.records.first(where: { "offline-" + $0.id == req.id }) {
                let items = manager.loadDanmuSnapshot(for: record).map {
                    DanmuItem(time: $0.time, color: String(format: "#%06X", $0.colorHex), text: $0.text)
                }
                if !items.isEmpty { danmuEngine.loadTimeline(items, label: "离线弹幕") }
            }
        } else if let biliCtx = req.bilibiliContext {
            container.liveDanmuService.disconnect()
            danmuEngine.clear()
            danmuMatchTask = Task {
                await danmuEngine.followBilibili(cid: biliCtx.cid, client: container.bilibiliClient) {
                    coordinator.currentTime
                }
            }
        } else if let ctx = req.vodContext {
            container.liveDanmuService.disconnect()
            danmuEngine.clear()
            if req.episodes.indices.contains(req.currentEpisodeIndex) {
                let label = req.episodes[req.currentEpisodeIndex].title
                guard !["预告", "花絮", "特辑", "幕后"].contains(where: { label.contains($0) }) else { return }
            }
            danmuMatchTask = Task {
                await danmuEngine.autoMatchVodDanmu(
                    keyword: ctx.vodName,
                    episodeNumber: SubtitleQueryBuilder.query(from: req).episode ?? (req.currentEpisodeIndex + 1)
                )
            }
        } else if req.danmuKeyword != nil {
            container.liveDanmuService.disconnect()
            danmuEngine.loadDemoStressDanmu(duration: 600, count: 360)
        } else {
            container.liveDanmuService.disconnect()
            danmuEngine.clear()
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

    private func closePlayer() {
        guard !isClosing else { return }
        isClosing = true
        closeTask?.cancel()
        autoHideTask?.cancel()
        danmuMatchTask?.cancel()
        container.liveDanmuService.disconnect()
        castManager.stopDiscovery()
        if coordinator.isPiPActive {
            coordinator.togglePiP()
        }
        coordinator.shutdown()

        let performDismiss: @MainActor () -> Void = {
            if container.activePlaybackRequest != nil {
                container.activePlaybackRequest = nil
            } else {
                dismiss()
            }
        }

        if OrientationManager.shared.isPhoneCurrentlyLandscape {
            // Rotate the full-screen black canvas back to portrait cleanly before dismissing
            // so the underlying root shell never animates/rotates twice.
            isHUDVisible = false
            OrientationManager.shared.exitPlayerOrientation()
            closeTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 220_000_000)
                performDismiss()
                // Safety valve: if UIKit ever swallowed the dismiss (e.g. mid-PiP transition), allow retrying back tap.
                try? await Task.sleep(nanoseconds: 450_000_000)
                isClosing = false
            }
        } else {
            OrientationManager.shared.exitPlayerOrientation()
            performDismiss()
            closeTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                isClosing = false
            }
        }
    }

    private func scheduleAutoHide() {
        guard !isTransientControlOpen else { return }
        autoHideTask?.cancel()
        guard isHUDVisible else { return }
        autoHideTask = Task {
            try? await Task.sleep(nanoseconds: 4_200_000_000)
            guard !Task.isCancelled, !isTransientControlOpen else { return }
            if coordinator.isPlaying {
                withAnimation(KinoMotion.resolve(.easeOut(duration: 0.20), reduceMotion: reduceMotion)) {
                    isHUDVisible = false
                }
            }
        }
    }
}
