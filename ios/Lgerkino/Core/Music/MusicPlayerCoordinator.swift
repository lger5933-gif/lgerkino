import AVFoundation
import Combine
import Foundation
import MediaPlayer
#if canImport(UIKit)
import UIKit
#endif

// MARK: - High-Frequency Playback Clock (Isolated from Main Player View Tree for Locked 120Hz UI)

/// Only the progress bar and the active timed words need the raw clock.
@MainActor
final class MusicLyricCursor: ObservableObject {
    @Published private(set) var index: Int?
    @Published fileprivate(set) var seekRevision: UInt64 = 0
    private var lyrics = MusicLyricDocument.empty
    private var offset: TimeInterval = 0

    func configure(_ document: MusicLyricDocument, offset: TimeInterval, time: TimeInterval) {
        lyrics = document
        self.offset = offset
        advance(to: time)
    }

    fileprivate func advance(to time: TimeInterval) {
        let next = lyrics.activeLineIndex(at: max(0, time + offset))
        if index != next { index = next }
    }
}

@MainActor
public final class MusicPlaybackClock: ObservableObject {
    let lyricCursor = MusicLyricCursor()
    @Published fileprivate(set) var playbackGeneration: UInt64 = 0

    nonisolated static func acceptsPreview(_ captured: UInt64?, current: UInt64) -> Bool {
        captured == current
    }
    @Published public var currentTime: TimeInterval = 0 {
        didSet { if scrubbingTime == nil { lyricCursor.advance(to: currentTime) } }
    }
    @Published public var duration: TimeInterval = 0
    /// Non-nil while the user is actively dragging the progress scrubber so lyrics preview in real time.
    @Published public var scrubbingTime: TimeInterval? = nil {
        didSet { lyricCursor.advance(to: effectiveTime) }
    }
    /// Incremented whenever a seek starts or settles on AVPlayer so lyric views immediately recenter.
    @Published public var seekRevision: UInt64 = 0 {
        didSet { lyricCursor.seekRevision = seekRevision }
    }

    public var effectiveTime: TimeInterval {
        scrubbingTime ?? currentTime
    }

    public var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(effectiveTime / duration, 0), 1)
    }
}

enum MusicClockCadence {
    static func interval(visible: Bool, background: Bool, remaining: TimeInterval,
                         crossfade: TimeInterval) -> TimeInterval {
        // Return to fine timing before a fade can begin, including on the lock screen.
        if visible && !background { return 0.06 }
        if crossfade >= 1, remaining > 0, remaining <= crossfade + 2 { return 0.06 }
        return 0.5
    }
}

// MARK: - Unified Music Player Coordinator (Single Source of Truth)

@MainActor
public final class MusicPlayerCoordinator: ObservableObject {
    @Published public private(set) var queue: [MusicTrack] = []
    @Published public private(set) var currentIndex: Int = 0
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var isBuffering: Bool = false
    @Published public private(set) var playbackMode: MusicPlaybackMode = .listLoop
    @Published public private(set) var playbackRate: Float = 1.0
    @Published public private(set) var isPrivateFM: Bool = false
    let sound = MusicSound()
    let listeningTest = MusicListeningTest()

    var canStartListeningTest: Bool {
        guard let item = soundItem, item.status == .readyToPlay, sound.device != nil,
              sound.channels > 0, !isCrossfading, !isAppInBackground, !isBuffering,
              pendingSeekTarget == nil, clock.scrubbingTime == nil, duckFadeTask == nil,
              isPlaying, player?.timeControlStatus == .playing else { return false }
        return (item.asset as? AVURLAsset)?.url.pathExtension.lowercased() != "m3u8"
    }

    func refreshSoundOutput() {
        let output = SoundOutput.live
        if output != sound.output {
            listeningTest.cancel(resume: false, reason: "输出设备已切换，未保存这次试听。")
            sound.connect(output)
        }
    }

    func pauseForListeningTest() {
        player?.pause()
        isPlaying = false
        lastListeningTickAt = nil
        updateNowPlayingInfo()
    }

    func resumeFromListeningTest() {
        guard !isPlaying, player?.currentItem?.status == .readyToPlay else { return }
        player?.playImmediately(atRate: playbackRate)
        isPlaying = true
        lastListeningTickAt = Date()
        updateNowPlayingInfo()
    }

    @Published public private(set) var activeQualityLabel: String = ""
    @Published public private(set) var activeSourceLabel: String = ""
    @Published public private(set) var statusBanner: String?
    @Published public private(set) var lyrics: MusicLyricDocument = .empty {
        didSet { refreshLyricCursor() }
    }
    @Published public private(set) var lyricTimeOffset: TimeInterval = 0 {
        didSet { refreshLyricCursor() }
    }

    private func refreshLyricCursor() {
        clock.lyricCursor.configure(lyrics, offset: lyricTimeOffset, time: clock.effectiveTime)
    }

    @Published public private(set) var sleepTimerRemainingMinutes: Int?
    @Published public private(set) var isDownloadingCurrent: Bool = false
    @Published public private(set) var isNextTrackPreloaded: Bool = false
    @Published public private(set) var artworkRevision: UInt64 = 0
    @Published public private(set) var recentlyPausedTrackForVideo: MusicTrack?
    @Published public private(set) var recentlyPausedAt: Date?
    @Published public private(set) var monthlyListeningSeconds: TimeInterval = 0

    // Persistent Discover Feed state (0ms instant reopen + progressive background SWR)
    @Published public private(set) var discoverDailyTracks: [MusicTrack] = []
    @Published public private(set) var discoverAppleTopSongs: [MusicTrack] = []
    @Published public private(set) var discoverAppleNewAlbums: [AppleMusicAlbumCard] = []
    @Published public private(set) var discoverNeteaseCharts: [MusicTrack] = []
    @Published public private(set) var isLoadingDiscoverFeed: Bool = false

    /// Isolated 16Hz time publisher so playback ticks only redraw progress bar & lyrics — never the vinyl carousel.
    public let clock = MusicPlaybackClock()

    public var currentTime: TimeInterval {
        get { clock.currentTime }
        set { if clock.currentTime != newValue { clock.currentTime = newValue } }
    }

    public var duration: TimeInterval {
        get { clock.duration }
        set { if clock.duration != newValue { clock.duration = newValue } }
    }

    public let store: MusicStore
    public let checkpointStore: PlaybackCheckpointStore
    public let netease: NeteaseMusicClient
    public let appleCatalog: AppleMusicCatalogClient
    public let pluginRuntime: MusicPluginRuntime
    public let router: MusicSourceRouter

    private struct PreloadedNextSlot {
        let track: MusicTrack
        let resolution: MusicStreamResolution
        var lyrics: MusicLyricDocument
        let resolvedAt: Date

        var isFresh: Bool {
            resolution.url.isFileURL || Date().timeIntervalSince(resolvedAt) < 180
        }
    }

    private var player: AVPlayer?
    private var fadingOutPlayer: AVPlayer?
    private var preloadedNextSlot: PreloadedNextSlot?
    private var preloadNextTask: Task<Void, Never>?
    private var preloadedForTrackID: String?
    private var preloadRetryAfter = Date.distantPast
    private var crossfadeTask: Task<Void, Never>?
    private var isCrossfading: Bool = false
    private var failedStreamURLsForCurrentTrack: Set<String> = []
    private var failoverAttemptsForCurrentTrack: Int = 0
    @Published private(set) var radioMode = RadioPreference(rawValue: UserDefaults.standard.string(forKey: "music.radio.mode") ?? "") ?? .mix
    @Published private(set) var recommendedLists: [MusicPlaylist] = []
    private var radioStarting = false
    private var radioRevision = 0
    private var radioDislikes = Set<String>()
    private var fmPrefetchTask: Task<Void, Never>?
    internal private(set) var playGeneration: UInt64 = 0 {
        didSet { clock.playbackGeneration = playGeneration }
    }
    private var lastManualSwitch: TimeInterval?
    static func switchDelay(sinceLast elapsed: TimeInterval?) -> UInt64 {
        guard let elapsed, elapsed >= 0, elapsed < 0.32 else { return 0 }
        return 90_000_000
    }
    private var switchDebounceTask: Task<Void, Never>?

    private var timeObserverToken: Any?
    private var clockInterval: TimeInterval = 0
    private var clockConsumers = Set<UUID>()
    private var clockRevision: UInt64 = 0
    private var endObserver: NSObjectProtocol?
    private var failedToEndObserver: NSObjectProtocol?
    private var itemStatusObserver: NSKeyValueObservation?
    private var timeControlStatusObserver: NSKeyValueObservation?
    private var audioInterruptionObserver: NSObjectProtocol?
    private var audioRouteChangeObserver: NSObjectProtocol?
    private var mediaServicesResetObserver: NSObjectProtocol?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var isAppInBackground: Bool = false
    // Both players publish to the same system centre. Music may finish an artwork
    // export or flush a checkpoint after video has already taken ownership.
    private(set) var videoOwnsNowPlaying = false
    private var livePlaybackTime: TimeInterval = 0
    #if canImport(UIKit)
    private var trackTransitionBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    #endif
    private var wasPlayingBeforeInterruption: Bool = false
    private var interruptionBeganAt: Date?
    private var interruptionResumeTask: Task<Void, Never>?
    private var startupWatchdogTask: Task<Void, Never>?
    private var resolveTask: Task<Void, Never>?
    private var resolveTimeoutTask: Task<Void, Never>?
    private var lyricTask: Task<Void, Never>?
    private var cacheTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var artworkEnrichTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?
    private var duckFadeTask: Task<Void, Never>?
    private var lastListeningTickAt: Date?
    private var unsavedListeningSeconds: TimeInterval = 0
    private var trackedListeningMonthKey: String = ""

    // Precise seek synchronization state (prevents periodic observer snap-back during async AVPlayer seeks)
    private var seekGeneration: UInt64 = 0
    private var pendingSeekTarget: TimeInterval?
    private var pendingSeekStartedAt: Date = .distantPast
    private var hdArtworkCache: [String: String] = [:]

    // Deterministic preview indices (single source of truth shared by iPad/iPhone Carousel, Pre-Cache, and Next/Prev)
    private var preselectedShuffleNextIndex: Int?
    private var shuffleHistoryIndices: [Int] = []

    // In-memory playlist track cache & Discover SWR timestamp
    private var playlistTracksMemoryCache: [String: (savedAt: Date, tracks: [MusicTrack])] = [:]
    private var playlistFetches: [String: Task<[MusicTrack]?, Never>] = [:]
    private var playlistWarmup: Task<Void, Never>?
    private var lastDiscoverRefreshAt: Date?
    private var lastDiscoverStorefront: String = ""

    private var cachedArtworkTrackID: String?
    private var cachedArtworkURL: String?
    #if canImport(UIKit)
    private let lockArtwork = MusicLockScreenArtwork()
    // One queue prediction only. No library-wide video downloads or encodes.
    private struct UpcomingPoster {
        let trackID: String
        let rawURL: String?
        let poster: MusicPoster
        let square: MPMediaItemArtwork

        func matches(_ track: MusicTrack, dark: Bool) -> Bool {
            trackID == track.id && rawURL == track.artworkURL && poster.dark == dark
        }
    }
    private var upcomingPoster: UpcomingPoster?
    private var cachedNowPlayingArtwork: MPMediaItemArtwork?
    private var cachedArtworkImage: UIImage?
    private var cachedArtworkIsHD1024: Bool = false
    private var animatedArtworkThemeIsDark: Bool = true
    #endif
    private var lastReportedNowPlayingDuration: TimeInterval = 0

    // Preserve standard queue while user toggles into Private FM and back
    private var savedStandardQueue: [MusicTrack] = []
    private var savedStandardIndex: Int = 0
    private var currentResolution: MusicStreamResolution?

    public var currentTrack: MusicTrack? {
        guard queue.indices.contains(currentIndex) else { return nil }
        return queue[currentIndex]
    }

    #if canImport(UIKit)
    /// Current track's decoded cover image strictly bound to `currentTrack?.id` (never stale across track switches).
    public var currentArtworkImage: UIImage? {
        guard let id = currentTrack?.id, cachedArtworkTrackID == id else { return nil }
        return cachedArtworkImage
    }
    #endif

    /// Exact index that `previousTrack()` will jump to (matches carousel left sleeve 100%).
    public var upcomingPreviousIndex: Int? {
        guard queue.count > 1 else { return nil }
        if playbackMode == .shuffle,
           let lastIdx = shuffleHistoryIndices.last,
           queue.indices.contains(lastIdx),
           lastIdx != currentIndex {
            return lastIdx
        }
        return (currentIndex - 1 + queue.count) % queue.count
    }

    /// Exact index that `nextTrack()` & crossfade will jump to (matches carousel right sleeve 100%).
    public var upcomingNextIndex: Int? {
        guard queue.count > 1 else { return nil }
        if isPrivateFM {
            if currentIndex + 1 < queue.count {
                return currentIndex + 1
            }
            return nil
        }
        if playbackMode == .shuffle {
            if let pre = preselectedShuffleNextIndex,
               queue.indices.contains(pre),
               pre != currentIndex {
                return pre
            }
            return (currentIndex + 1) % queue.count
        }
        if currentIndex + 1 < queue.count {
            return currentIndex + 1
        }
        return playbackMode == .sequential ? nil : 0
    }

    public var previousPreviewTrack: MusicTrack? {
        guard let idx = upcomingPreviousIndex, queue.indices.contains(idx) else { return nil }
        return queue[idx]
    }

    public var nextPreviewTrack: MusicTrack? {
        guard let idx = upcomingNextIndex, queue.indices.contains(idx) else { return nil }
        return queue[idx]
    }

    private func syncUpcomingIndices(resetShuffleHistory: Bool = false) {
        if resetShuffleHistory {
            shuffleHistoryIndices.removeAll()
        }
        guard queue.count > 1 else {
            preselectedShuffleNextIndex = nil
            return
        }
        if playbackMode == .shuffle {
            if preselectedShuffleNextIndex == nil
                || preselectedShuffleNextIndex == currentIndex
                || !(queue.indices.contains(preselectedShuffleNextIndex ?? -1)) {
                var candidate = currentIndex
                for _ in 0..<8 where candidate == currentIndex {
                    candidate = Int.random(in: 0..<queue.count)
                }
                if candidate == currentIndex {
                    candidate = (currentIndex + 1) % queue.count
                }
                preselectedShuffleNextIndex = candidate
            }
        } else {
            preselectedShuffleNextIndex = nil
        }

        // Proactively append next FM batch before reaching the tail so FM carousel & pre-cache always have the exact next track
        if isPrivateFM && currentIndex >= queue.count - 2 {
            prefetchPrivateFMBatchIfNeeded()
        }
    }

    public var progress: Double {
        clock.progress
    }

    public var isCurrentTrackLiked: Bool {
        guard let track = currentTrack else { return false }
        return store.isFavorite(track)
    }

    public var monthlyListeningHours: Double {
        monthlyListeningSeconds / 3600.0
    }

    public convenience init(
        keychain: KeychainStore,
        store: MusicStore? = nil,
        checkpointStore: PlaybackCheckpointStore = PlaybackCheckpointStore()
    ) {
        let resolvedStore = store ?? MusicStore()
        self.init(keychain: keychain, resolvedStore: resolvedStore, checkpointStore: checkpointStore,
                  checkpoint: checkpointStore.load(), playlists: resolvedStore.loadCachedNeteasePlaylists(),
                  feed: resolvedStore.loadDiscoverSnapshot())
    }

    init(keychain: KeychainStore, resolvedStore: MusicStore, checkpointStore: PlaybackCheckpointStore,
         checkpoint: PlaybackCheckpoint?, playlists: [MusicPlaylist]?, feed: MusicDiscoverFeedSnapshot?) {
        let netease = NeteaseMusicClient(keychain: keychain)
        let apple = AppleMusicCatalogClient()
        let runtime = MusicPluginRuntime()
        self.store = resolvedStore
        self.checkpointStore = checkpointStore
        self.netease = netease
        self.appleCatalog = apple
        self.pluginRuntime = runtime
        self.router = MusicSourceRouter(
            netease: netease,
            appleCatalog: apple,
            pluginRuntime: runtime,
            store: resolvedStore
        )

        restoreSavedSnapshot(checkpoint)
        hydratePersistentCaches(playlists, feed)
        hydrateMonthlyListeningMetrics()
        netease.onPlaylistsUpdated = { [weak resolvedStore] lists in
            resolvedStore?.saveCachedNeteasePlaylists(lists)
        }
        configureRemoteCommands()
        configureAudioSessionObservers()
        configureLifecycleCheckpointing()
    }

    private func hydratePersistentCaches(_ playlists: [MusicPlaylist]?, _ feed: MusicDiscoverFeedSnapshot?) {
        if let cachedPlaylists = playlists, !cachedPlaylists.isEmpty {
            netease.hydrateCachedPlaylists(cachedPlaylists)
        }
        if let snap = feed {
            self.discoverDailyTracks = snap.dailyTracks
            self.discoverAppleTopSongs = snap.appleTopSongs
            self.discoverAppleNewAlbums = snap.appleNewAlbums
            self.discoverNeteaseCharts = snap.neteaseChartTracks
            self.lastDiscoverRefreshAt = snap.savedAt
            self.lastDiscoverStorefront = snap.storefront
        }
    }

    private func restoreSavedSnapshot(_ checkpoint: PlaybackCheckpoint?) {
        if let checkpoint, !checkpoint.queue.isEmpty {
            self.queue = checkpoint.queue
            self.currentIndex = checkpoint.resolvedTrackIndex()
            self.currentTime = checkpoint.positionSeconds
            self.livePlaybackTime = checkpoint.positionSeconds
            self.duration = max(checkpoint.durationSeconds, currentTrack?.duration ?? 0)
            self.playbackMode = checkpoint.playbackMode
            self.isPrivateFM = checkpoint.isPrivateFM
            syncUpcomingIndices(resetShuffleHistory: true)
            if let track = currentTrack {
                let storedOffset = store.lyricOffset(for: track.id)
                self.lyricTimeOffset = abs(checkpoint.lyricOffset) > 0.001 ? checkpoint.lyricOffset : storedOffset
                refreshNowPlayingArtwork(for: track)
                enrichHDArtworkIfNeeded(for: track)
                prewarmAdjacentArtwork()
                updateNowPlayingInfo()
            }
            return
        }

        let doc = store.document
        if !doc.lastQueue.isEmpty {
            self.queue = doc.lastQueue
            self.currentIndex = max(0, min(doc.lastTrackIndex, doc.lastQueue.count - 1))
            self.currentTime = doc.lastPlaybackPosition
            self.livePlaybackTime = doc.lastPlaybackPosition
            self.duration = currentTrack?.duration ?? 0
            self.isPrivateFM = doc.lastWasPrivateFM
            syncUpcomingIndices(resetShuffleHistory: true)
            if let track = currentTrack {
                self.lyricTimeOffset = store.lyricOffset(for: track.id)
                refreshNowPlayingArtwork(for: track)
                enrichHDArtworkIfNeeded(for: track)
                prewarmAdjacentArtwork()
                updateNowPlayingInfo()
            }
        }
    }

    /// Loads initial Apple Music / NetEase starter queue on first entry if queue is empty so the player is immediately alive.
    public func ensureStarterQueueIfEmpty() async {
        // MusicDiscoverView loads its feed on entry. Keep those parallel
        // requests and published section updates off the initial player path.
        guard queue.isEmpty else {
            syncUpcomingIndices()
            prewarmAdjacentArtwork()
            return
        }
        if !discoverAppleTopSongs.isEmpty {
            self.queue = Array(discoverAppleTopSongs.prefix(20))
            self.currentIndex = 0
            self.duration = queue.first?.duration ?? 0
            syncUpcomingIndices(resetShuffleHistory: true)
            if let first = queue.first {
                self.lyricTimeOffset = store.lyricOffset(for: first.id)
                loadLyrics(for: first, matchedNeteaseID: nil)
                refreshNowPlayingArtwork(for: first)
            }
            prewarmAdjacentArtwork()
            return
        }
        let starterGeneration = playGeneration
        if let top = try? await appleCatalog.fetchTopSongs(storefront: store.config.appleStorefront, limit: 20), !top.isEmpty {
            guard !Task.isCancelled, queue.isEmpty, playGeneration == starterGeneration else { return }
            self.queue = top
            self.currentIndex = 0
            self.duration = top.first?.duration ?? 0
            syncUpcomingIndices(resetShuffleHistory: true)
            if let first = top.first {
                self.lyricTimeOffset = store.lyricOffset(for: first.id)
                loadLyrics(for: first, matchedNeteaseID: nil)
                refreshNowPlayingArtwork(for: first)
            }
            prewarmAdjacentArtwork()
            return
        }
        if let ncm = try? await netease.fetchOfficialChartTracks(limit: 20), !ncm.isEmpty {
            guard !Task.isCancelled, queue.isEmpty, playGeneration == starterGeneration else { return }
            self.queue = ncm
            self.currentIndex = 0
            self.duration = ncm.first?.duration ?? 0
            syncUpcomingIndices(resetShuffleHistory: true)
            if let first = ncm.first {
                self.lyricTimeOffset = store.lyricOffset(for: first.id)
                refreshNowPlayingArtwork(for: first)
            }
            prewarmAdjacentArtwork()
        }
    }

    // MARK: - Instant SWR Music Discover Feed & Playlist Track Cache

    public func loadDiscoverFeedIfNeeded(force: Bool = false) async {
        let sf = store.config.appleStorefront
        let isFresh: Bool = {
            guard !force,
                  lastDiscoverStorefront == sf,
                  let refreshed = lastDiscoverRefreshAt,
                  Calendar.current.isDateInToday(refreshed),
                  Date().timeIntervalSince(refreshed) < 900,
                  !discoverAppleTopSongs.isEmpty || !discoverNeteaseCharts.isEmpty else {
                return false
            }
            return true
        }()
        if isFresh && !recommendedLists.isEmpty { return }

        let hadAnyContent = !discoverAppleTopSongs.isEmpty || !discoverNeteaseCharts.isEmpty || !discoverDailyTracks.isEmpty
        if !hadAnyContent {
            isLoadingDiscoverFeed = true
        }

        // Stream each feed section as soon as it arrives instead of waiting for the slowest API
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                guard let self else { return }
                if let s = try? await self.appleCatalog.fetchTopSongs(storefront: sf, limit: 25), !s.isEmpty {
                    await MainActor.run {
                        self.discoverAppleTopSongs = s
                        self.isLoadingDiscoverFeed = false
                    }
                }
            }
            group.addTask { [weak self] in
                guard let self else { return }
                if let a = try? await self.appleCatalog.fetchNewAlbums(storefront: sf, limit: 18), !a.isEmpty {
                    await MainActor.run {
                        self.discoverAppleNewAlbums = a
                    }
                }
            }
            group.addTask { [weak self] in
                guard let self else { return }
                if let c = try? await self.netease.fetchOfficialChartTracks(limit: 20), !c.isEmpty {
                    await MainActor.run {
                        self.discoverNeteaseCharts = c
                        self.isLoadingDiscoverFeed = false
                    }
                }
            }
            group.addTask { [weak self] in
                guard let self, let lists = try? await self.netease.recommendedPlaylists(), !lists.isEmpty else { return }
                await MainActor.run { self.recommendedLists = lists.shuffled() }
            }
            if netease.isAuthenticated {
                group.addTask { [weak self] in
                    guard let self else { return }
                    if let d = try? await self.netease.fetchDailyRecommendations(), !d.isEmpty {
                        await MainActor.run {
                            self.discoverDailyTracks = d
                            self.isLoadingDiscoverFeed = false
                        }
                    }
                }
            }
        }

        isLoadingDiscoverFeed = false
        lastDiscoverRefreshAt = Date()
        lastDiscoverStorefront = sf

        let snapshot = MusicDiscoverFeedSnapshot(
            storefront: sf,
            savedAt: Date(),
            dailyTracks: discoverDailyTracks,
            appleTopSongs: discoverAppleTopSongs,
            appleNewAlbums: discoverAppleNewAlbums,
            neteaseChartTracks: discoverNeteaseCharts
        )
        store.saveDiscoverSnapshot(snapshot)
    }

    /// SwiftUI initializers must never synchronously open or decode a playlist.
    public func cachedPlaylistTracks(playlistID: String) -> [MusicTrack]? {
        playlistTracksMemoryCache[playlistID]?.tracks
    }

    public func loadCachedPlaylistTracks(playlistID: String) async -> [MusicTrack]? {
        if let cached = cachedPlaylistTracks(playlistID: playlistID) { return cached }
        let disk = await store.loadCachedPlaylistTracks(playlistID: playlistID)
        // A simultaneous refresh may have installed newer tracks during the read.
        if let cached = cachedPlaylistTracks(playlistID: playlistID) { return cached }
        guard let disk, !disk.tracks.isEmpty else { return nil }
        rememberPlaylist(playlistID, tracks: disk.tracks, savedAt: disk.savedAt)
        return disk.tracks
    }

    private func rememberPlaylist(_ id: String, tracks: [MusicTrack], savedAt: Date) {
        if playlistTracksMemoryCache.count >= 16, playlistTracksMemoryCache[id] == nil,
           let oldest = playlistTracksMemoryCache.min(by: { $0.value.savedAt < $1.value.savedAt }) {
            playlistTracksMemoryCache.removeValue(forKey: oldest.key)
        }
        playlistTracksMemoryCache[id] = (savedAt, tracks)
    }

    /// A warm-up and a tap on the same playlist share a single request.
    public func fetchPlaylistTracksSWR(playlistID: String, forceRefresh: Bool = false) async -> [MusicTrack]? {
        guard !playlistID.isEmpty, !Task.isCancelled else { return nil }
        if let running = playlistFetches[playlistID] { return await running.value }
        let task = Task { [weak self] () -> [MusicTrack]? in
            guard let self else { return nil }
            defer { self.playlistFetches[playlistID] = nil }
            let cached = await self.loadCachedPlaylistTracks(playlistID: playlistID)
            if !forceRefresh, let mem = self.playlistTracksMemoryCache[playlistID],
               Date().timeIntervalSince(mem.savedAt) < 600 {
                return mem.tracks
            }
            guard let fetched = try? await self.netease.fetchPlaylistDetail(playlistID: playlistID),
                  !fetched.tracks.isEmpty else { return cached }
            self.rememberPlaylist(playlistID, tracks: fetched.tracks, savedAt: Date())
            self.store.saveCachedPlaylistTracks(playlistID: playlistID, tracks: fetched.tracks)
            return fetched.tracks
        }
        playlistFetches[playlistID] = task
        return await task.value
    }

    public func prewarmTopUserPlaylists() {
        let topIDs = netease.userPlaylists.prefix(3).compactMap(\.remoteID)
        guard !topIDs.isEmpty, playlistWarmup == nil else { return }
        playlistWarmup = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.playlistWarmup = nil }
            for rid in topIDs {
                guard !Task.isCancelled else { return }
                _ = await self.fetchPlaylistTracksSWR(playlistID: rid)
            }
        }
    }

    // MARK: - Per-Track Lyric Sync Fine-Tuning

    public func adjustLyricOffset(by delta: TimeInterval) {
        guard let track = currentTrack else { return }
        let next = max(-10.0, min(10.0, ((lyricTimeOffset + delta) * 100).rounded() / 100))
        lyricTimeOffset = next
        store.setLyricOffset(next, for: track.id)
        persistSnapshot()
        KinoHaptics.shared.selection()
    }

    public func resetLyricOffset() {
        guard let track = currentTrack else { return }
        lyricTimeOffset = 0
        store.setLyricOffset(0, for: track.id)
        persistSnapshot()
        KinoHaptics.shared.selection()
    }

    // MARK: - Playback Controls

    public func play(tracks: [MusicTrack], startingAt index: Int = 0, exitFM: Bool = true) {
        guard !tracks.isEmpty else { return }
        if exitFM && (isPrivateFM || radioStarting) {
            stopRadioRequests()
            isPrivateFM = false
        }
        invalidatePreloadedNext()
        queue = tracks
        currentIndex = max(0, min(index, tracks.count - 1))
        syncUpcomingIndices(resetShuffleHistory: true)
        startCurrentTrack(autoplay: true)
    }

    public func playSingle(_ track: MusicTrack) {
        invalidatePreloadedNext()
        if let idx = queue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = idx
            syncUpcomingIndices()
            startCurrentTrack(autoplay: true)
        } else {
            if queue.isEmpty {
                queue = [track]
                currentIndex = 0
            } else {
                let insertIdx = min(currentIndex + 1, queue.count)
                queue.insert(track, at: insertIdx)
                currentIndex = insertIdx
            }
            syncUpcomingIndices()
            startCurrentTrack(autoplay: true)
        }
    }

    public func enqueueNext(_ track: MusicTrack) {
        guard !queue.isEmpty else {
            playSingle(track)
            return
        }
        let insertIdx = min(currentIndex + 1, queue.count)
        queue.insert(track, at: insertIdx)
        if playbackMode == .shuffle {
            preselectedShuffleNextIndex = insertIdx
        }
        invalidatePreloadedNext()
        syncUpcomingIndices()
        prewarmAdjacentArtwork()
        showBanner("已添加到下一首播放")
    }

    private var pauseRevision = 0

    public func togglePlayPause() {
        listeningTest.cancel(resume: false)
        KinoHaptics.shared.tap()
        if isPlaying && (resolveTask != nil || switchDebounceTask != nil) {
            pause()
            return
        }
        switchDebounceTask?.cancel()
        switchDebounceTask = nil
        cancelDuckFadeAndRestoreVolume()
        if player?.currentItem == nil || player?.currentItem?.status == .failed {
            if currentTrack != nil {
                startCurrentTrack(autoplay: true, resumeAt: currentTime > 0.5 ? currentTime : 0)
            } else {
                let revision = pauseRevision
                let generation = playGeneration
                Task {
                    await ensureStarterQueueIfEmpty()
                    if revision == pauseRevision, generation == playGeneration, currentTrack != nil {
                        startCurrentTrack(autoplay: true)
                    }
                }
            }
            return
        }
        if isPlaying {
            pause()
        } else {
            dismissVideoResumePrompt()
            activateAudioSession()
            player?.playImmediately(atRate: playbackRate)
            isPlaying = true
            lastListeningTickAt = Date()
            updateNowPlayingInfo()
        }
    }

    public func pause() {
        listeningTest.cancel(resume: false)
        pauseRevision &+= 1
        stopRadioRequests()
        resolveTask?.cancel()
        resolveTask = nil
        resolveTimeoutTask?.cancel()
        resolveTimeoutTask = nil
        isBuffering = false
        switchDebounceTask?.cancel()
        switchDebounceTask = nil
        cancelDuckFadeAndRestoreVolume()
        wasPlayingBeforeInterruption = false
        interruptionResumeTask?.cancel()
        interruptionResumeTask = nil
        cancelActiveCrossfade()
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
        player?.pause()
        isPlaying = false
        endTrackTransitionBackgroundTask()
        lastListeningTickAt = nil
        flushListeningMetrics()
        persistSnapshot()
        updateNowPlayingInfo()
    }

    /// Invoked when leaving Music Mode for Cinema or when a video begins playing.
    public func pauseForCinemaMode() {
        guard isPlaying || player != nil || resolveTask != nil || switchDebounceTask != nil else {
            pauseRevision &+= 1
            stopRadioRequests()
            return
        }
        pause()
    }

    /// Smoothly fades out audio volume over `duration` (default 400ms linear fade) before pausing,
    /// recording the paused track so the shell can offer a subtle resume toast once video playback ends.
    public func fadeOutAndPauseForVideo(duration: TimeInterval = 0.40) {
        listeningTest.cancel(resume: false)
        videoOwnsNowPlaying = true
        if resolveTask != nil || switchDebounceTask != nil || player?.currentItem == nil {
            pauseForCinemaMode()
            return
        }
        pauseRevision &+= 1
        stopRadioRequests()
        switchDebounceTask?.cancel()
        switchDebounceTask = nil
        duckFadeTask?.cancel()
        duckFadeTask = nil
        wasPlayingBeforeInterruption = false
        interruptionResumeTask?.cancel()
        interruptionResumeTask = nil
        cancelActiveCrossfade()
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil

        let wasActivelyPlaying = isPlaying || (player?.timeControlStatus == .playing)
        guard wasActivelyPlaying, let activePlayer = player, let track = currentTrack else {
            if isPlaying {
                pause()
            }
            return
        }

        recentlyPausedTrackForVideo = track
        recentlyPausedAt = Date()
        lastListeningTickAt = nil
        flushListeningMetrics()

        guard duration > 0.02 else {
            activePlayer.pause()
            activePlayer.volume = 1.0
            isPlaying = false
            persistSnapshot()
            updateNowPlayingInfo()
            return
        }

        let startVolume = max(0.05, min(1.0, activePlayer.volume))
        let steps = max(8, Int((duration / 0.025).rounded()))
        let stepNs = UInt64((duration / Double(steps)) * 1_000_000_000)

        duckFadeTask = Task { [weak self, weak activePlayer] in
            for step in 1...steps {
                try? await Task.sleep(nanoseconds: stepNs)
                if Task.isCancelled { return }
                let fraction = Float(step) / Float(steps)
                activePlayer?.volume = max(0.0, startVolume * (1.0 - fraction))
            }
            guard !Task.isCancelled else { return }
            activePlayer?.pause()
            activePlayer?.volume = 1.0
            guard let self else { return }
            self.isPlaying = false
            self.duckFadeTask = nil
            self.persistSnapshot()
            self.updateNowPlayingInfo()
        }
    }

    /// Clears the pending resume-after-video prompt state.
    public func dismissVideoResumePrompt() {
        recentlyPausedTrackForVideo = nil
        recentlyPausedAt = nil
    }

    /// Resumes the track that was ducked/paused for video playback.
    public func resumeAfterVideo() {
        cancelDuckFadeAndRestoreVolume()
        let resumeTarget = recentlyPausedTrackForVideo ?? currentTrack
        dismissVideoResumePrompt()
        guard resumeTarget != nil else { return }

        if let target = resumeTarget, currentTrack?.id != target.id {
            playSingle(target)
            return
        }

        if player?.currentItem == nil || player?.currentItem?.status == .failed {
            startCurrentTrack(autoplay: true, resumeAt: currentTime > 0.5 ? currentTime : 0)
        } else {
            activateAudioSession()
            player?.volume = 1.0
            player?.playImmediately(atRate: playbackRate)
            isPlaying = true
            lastListeningTickAt = Date()
            updateNowPlayingInfo()
        }
    }

    private func cancelDuckFadeAndRestoreVolume() {
        if duckFadeTask != nil {
            duckFadeTask?.cancel()
            duckFadeTask = nil
            player?.volume = 1.0
        }
    }

    /// Persists accumulated listening seconds for the current calendar month (`YYYY-MM`).
    public func flushListeningMetrics() {
        ensureCurrentListeningMonthKey()
        guard unsavedListeningSeconds > 0 else { return }
        monthlyListeningSeconds += unsavedListeningSeconds
        unsavedListeningSeconds = 0
        UserDefaults.standard.set(monthlyListeningSeconds, forKey: listeningDefaultsKey(for: trackedListeningMonthKey))
    }

    private func hydrateMonthlyListeningMetrics() {
        let monthKey = Self.currentListeningMonthKey()
        trackedListeningMonthKey = monthKey
        monthlyListeningSeconds = UserDefaults.standard.double(forKey: listeningDefaultsKey(for: monthKey))
    }

    private func ensureCurrentListeningMonthKey() {
        let key = Self.currentListeningMonthKey()
        if trackedListeningMonthKey != key {
            trackedListeningMonthKey = key
            unsavedListeningSeconds = 0
            monthlyListeningSeconds = UserDefaults.standard.double(forKey: listeningDefaultsKey(for: key))
        }
    }

    private func listeningDefaultsKey(for monthKey: String) -> String {
        "lgerkino.music.monthlyListeningSeconds.\(monthKey)"
    }

    private static func currentListeningMonthKey() -> String {
        let components = Calendar.current.dateComponents([.year, .month], from: Date())
        let year = components.year ?? 2026
        let month = components.month ?? 1
        return String(format: "%04d-%02d", year, month)
    }

    private func accumulateListeningTimeIfPlaying(_ nowPlaying: Bool) {
        guard nowPlaying else {
            lastListeningTickAt = nil
            return
        }
        let now = Date()
        if let prev = lastListeningTickAt {
            let delta = now.timeIntervalSince(prev)
            if delta > 0 && delta <= 2.0 {
                unsavedListeningSeconds += delta
                if unsavedListeningSeconds >= 5.0 {
                    flushListeningMetrics()
                }
            }
        }
        lastListeningTickAt = now
    }

    public func nextTrack(userInitiated: Bool = true) {
        guard !queue.isEmpty else { return }
        if userInitiated { KinoHaptics.shared.selection() }

        if isPrivateFM {
            if currentIndex + 1 < queue.count {
                let targetIdx = currentIndex + 1
                advanceToIndex(targetIdx, microCrossfade: userInitiated)
            } else {
                Task { await fetchAndAdvanceFM() }
            }
            return
        }

        if !userInitiated && playbackMode == .singleLoop {
            seek(to: 0)
            player?.playImmediately(atRate: playbackRate)
            isPlaying = true
            return
        }

        if let targetIdx = upcomingNextIndex, queue.indices.contains(targetIdx) {
            if playbackMode == .shuffle {
                shuffleHistoryIndices.append(currentIndex)
                if shuffleHistoryIndices.count > 40 {
                    shuffleHistoryIndices.removeFirst()
                }
                preselectedShuffleNextIndex = nil
            }
            advanceToIndex(targetIdx, microCrossfade: userInitiated)
        } else if userInitiated {
            advanceToIndex(0, microCrossfade: true)
        } else {
            pause()
        }
    }

    public func previousTrack() {
        guard !queue.isEmpty else { return }
        KinoHaptics.shared.selection()
        if currentTime > 4.0 && queue.count == 1 {
            seek(to: 0)
            return
        }
        if playbackMode == .shuffle, let prevIdx = shuffleHistoryIndices.popLast(), queue.indices.contains(prevIdx) {
            preselectedShuffleNextIndex = currentIndex
            advanceToIndex(prevIdx, microCrossfade: true)
            return
        }
        let prevIdx = (currentIndex - 1 + queue.count) % queue.count
        advanceToIndex(prevIdx, microCrossfade: true)
    }

    /// Start single skips immediately. Coalesce resolution only during bursts.
    private func advanceToIndex(_ targetIdx: Int, microCrossfade: Bool) {
        scheduleTrackSwitch(to: targetIdx, debounced: microCrossfade)
    }

    private func scheduleTrackSwitch(to targetIdx: Int, debounced: Bool) {
        guard queue.indices.contains(targetIdx) else { return }
        let targetTrack = queue[targetIdx]

        let now = ProcessInfo.processInfo.systemUptime
        let delayNs = debounced ? Self.switchDelay(sinceLast: lastManualSwitch.map { now - $0 }) : 0
        lastManualSwitch = debounced ? now : nil
        let slot = preloadedNextSlot
        invalidatePreloadedNext()
        if let slot, slot.track.id == targetTrack.id, slot.isFresh {
            currentIndex = targetIdx
            syncUpcomingIndices()
            promotePreloadedSlot(slot, crossfadeDuration: 0)
            return
        }

        // Instant UI update & generation bump before any async work or debounce timer.
        playGeneration &+= 1
        let gen = playGeneration
        cancelAllInFlightTrackTasks(stopPlayer: true)

        currentIndex = targetIdx
        syncUpcomingIndices()

        seekGeneration &+= 1
        pendingSeekTarget = nil
        clock.scrubbingTime = nil
        failedStreamURLsForCurrentTrack.removeAll()
        failoverAttemptsForCurrentTrack = 0

        isBuffering = true
        isPlaying = true
        currentTime = 0
        livePlaybackTime = 0
        duration = targetTrack.duration
        lastReportedNowPlayingDuration = targetTrack.duration
        lyrics = .empty
        lyricTimeOffset = store.lyricOffset(for: targetTrack.id)
        activeSourceLabel = targetTrack.sourceLabel
        activeQualityLabel = targetTrack.qualityTag ?? store.config.preferredQuality.shortBadge

        // Keep process alive across silent gap between tracks in background audio mode.
        beginTrackTransitionBackgroundTask()

        // Immediately clear stale Lock Screen / Dynamic Island artwork so fast switches never show the previous track's cover.
        clearNowPlayingForTrackSwitch(targetTrack)

        if delayNs > 0 {
            switchDebounceTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, let self, self.playGeneration == gen else { return }
                self.switchDebounceTask = nil
                self.beginTrackWork(targetTrack, autoplay: true, resumeAt: 0, generation: gen)
            }
        } else {
            beginTrackWork(targetTrack, autoplay: true, resumeAt: 0, generation: gen)
        }
    }

    private func cancelAllInFlightTrackTasks(stopPlayer: Bool) {
        listeningTest.cancel(resume: false)
        switchDebounceTask?.cancel()
        switchDebounceTask = nil
        cancelDuckFadeAndRestoreVolume()
        cancelActiveCrossfade()
        resolveTask?.cancel()
        resolveTask = nil
        resolveTimeoutTask?.cancel()
        resolveTimeoutTask = nil
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
        lyricTask?.cancel()
        lyricTask = nil
        cacheTask?.cancel()
        cacheTask = nil
        artworkTask?.cancel()
        artworkTask = nil
        #if canImport(UIKit)
        lockArtwork.reset()
        #endif
        artworkEnrichTask?.cancel()
        artworkEnrichTask = nil
        prewarmTask?.cancel()
        prewarmTask = nil
        store.cancelBackgroundAutoCache()
        // Each probe is cancelled by its owning task. A delayed session-wide
        // cancellation here can kill the new song's already running requests.

        if stopPlayer {
            sound.startItem()
            teardownObservers()
            player?.pause()
            teardownCurrentItem(player?.currentItem)
            player?.replaceCurrentItem(with: nil)
            currentResolution = nil
        }
    }

    /// Explicitly cancels pending seeks, detaches MTAudioProcessingTap, and closes underlying CoreMedia HTTP Range sockets.
    private func teardownCurrentItem(_ item: AVPlayerItem?) {
        guard let item else { return }
        item.cancelPendingSeeks()
        item.audioMix = nil
        if let urlAsset = item.asset as? AVURLAsset {
            urlAsset.cancelLoading()
        }
    }

    private func clearNowPlayingForTrackSwitch(_ track: MusicTrack) {
        MusicRhythmEngine.shared.configureForTrack(id: track.id)
        #if canImport(UIKit)
        cachedArtworkTrackID = track.id
        cachedArtworkURL = track.artworkURL
        cachedNowPlayingArtwork = nil
        cachedArtworkImage = nil
        cachedArtworkIsHD1024 = false
        artworkRevision &+= 1
        let warm = upcomingPoster
        upcomingPoster = nil
        if #available(iOS 26.0, *), isPlaying, !videoOwnsNowPlaying, let warm,
           warm.matches(track, dark: animatedArtworkThemeIsDark),
           !UIAccessibility.isReduceMotionEnabled {
            cachedNowPlayingArtwork = warm.square
            cachedArtworkImage = warm.poster.image
            // Prepared with the same full-size cache request as fetchArtworkImage.
            cachedArtworkIsHD1024 = true
            lockArtwork.install(warm.poster, aspects: MusicLockScreenArtwork.supported)
            updateNowPlayingInfo()
            return
        }
        #endif
        updateNowPlayingInfo(skipArtwork: true)
    }

    private func beginTrackWork(_ track: MusicTrack, autoplay: Bool, resumeAt: TimeInterval, generation gen: UInt64) {
        resolveAndMountTrack(track, autoplay: autoplay, resumeAt: resumeAt, generation: gen)
        refreshNowPlayingArtwork(for: track, generation: gen)
        loadLyrics(for: track, matchedNeteaseID: nil, matchedTrack: nil, generation: gen)

        // Local poster preparation can start independently of speculative network
        // requests. Reordering the queue must not cancel the current HD upgrade.
        prewarmAdjacentArtwork(deferNetwork: true)
        artworkEnrichTask?.cancel()
        artworkEnrichTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self, self.playGeneration == gen, self.currentTrack?.id == track.id else { return }
            self.artworkEnrichTask = nil
            self.enrichHDArtworkIfNeeded(for: track, generation: gen)
        }

        store.recordHistory(track)
        persistSnapshot()
    }

    public func beginOrUpdateScrub(to seconds: TimeInterval) {
        let effectiveDuration = max(duration, currentTrack?.duration ?? 0)
        let clamped = effectiveDuration > 0 ? max(0, min(seconds, effectiveDuration)) : max(0, seconds)
        clock.scrubbingTime = clamped
    }

    public func endScrubWithoutSeek() {
        clock.scrubbingTime = nil
    }

    public func seek(to seconds: TimeInterval) {
        listeningTest.cancel(resume: false)
        cancelActiveCrossfade()
        clock.scrubbingTime = nil
        let effectiveDuration = max(duration, currentTrack?.duration ?? 0)
        let clamped = effectiveDuration > 0 ? max(0, min(seconds, effectiveDuration)) : max(0, seconds)

        seekGeneration &+= 1
        let gen = seekGeneration
        currentTime = clamped
        livePlaybackTime = clamped
        clock.seekRevision &+= 1

        guard let player, player.currentItem != nil, resolveTask == nil else {
            pendingSeekTarget = nil
            persistSnapshot()
            updateNowPlayingInfo()
            return
        }

        pendingSeekTarget = clamped
        pendingSeekStartedAt = Date()
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.seekGeneration == gen else { return }
                self.pendingSeekTarget = nil
                if finished, let actual = self.player?.currentTime() {
                    let actualSec = CMTimeGetSeconds(actual)
                    if actualSec.isFinite && actualSec >= 0 {
                        self.livePlaybackTime = actualSec
                        self.currentTime = actualSec
                    }
                }
                self.clock.seekRevision &+= 1
                self.persistSnapshot()
                self.updateNowPlayingInfo()
            }
        }
        persistSnapshot()
        updateNowPlayingInfo()
    }

    public func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying {
            player?.rate = rate
        }
        updateNowPlayingInfo()
        showBanner(String(format: "倍速 %.2gx", rate))
    }

    public func cyclePlaybackMode() {
        playbackMode = playbackMode.next
        invalidatePreloadedNext()
        syncUpcomingIndices()
        prewarmAdjacentArtwork()
        persistSnapshot()
        KinoHaptics.shared.selection()
        showBanner(playbackMode.displayName)
    }

    public func setCrossfadeSeconds(_ seconds: Double) {
        let clamped = max(0, min(seconds, 10))
        store.updateConfig { $0.crossfadeSeconds = clamped }
        KinoHaptics.shared.selection()
        showBanner(clamped > 0 ? String(format: "无缝过渡 %.0f 秒", clamped) : "已关闭无缝过渡")
    }

    var soundItem: AVPlayerItem? { player?.currentItem }

    public func setQuality(_ quality: MusicAudioQuality) {
        guard quality != store.config.preferredQuality else { return }
        store.updateConfig { $0.preferredQuality = quality }
        invalidatePreloadedNext()
        showBanner("音质已设为 \(quality.displayName)")
        if let track = currentTrack, player?.currentItem != nil || isBuffering,
           store.savedAudioURL(for: track) == nil {
            startCurrentTrack(autoplay: isPlaying, resumeAt: currentTime)
        }
    }

    public func switchToAlternateTrack(_ alternate: MusicTrack) {
        guard queue.indices.contains(currentIndex) else { return }
        let originalTrack = queue[currentIndex]
        let resumeAt = currentTime
        store.removeAutoCache(for: originalTrack)
        store.removeAutoCache(for: alternate)
        store.saveRememberedSource(
            for: originalTrack,
            matchedTrack: alternate,
            qualityLabel: alternate.qualityTag ?? store.config.preferredQuality.shortBadge,
            sourceLabel: alternate.sourceLabel,
            isManual: true
        )
        var updated = originalTrack
        updated.sourceKind = alternate.sourceKind
        updated.sourceID = alternate.sourceID
        updated.pluginID = alternate.pluginID
        updated.pluginName = alternate.pluginName
        updated.pluginExtraJSON = alternate.pluginExtraJSON
        updated.streamURL = alternate.streamURL
        updated.streamHeaders = alternate.streamHeaders
        updated.qualityTag = alternate.qualityTag
        if let altArt = alternate.artworkURL,
           MusicArtworkURLNormalizer.shouldUpgrade(existing: updated.artworkURL, with: altArt) {
            updated.artworkURL = altArt
        }
        queue[currentIndex] = updated
        startCurrentTrack(autoplay: true, resumeAt: resumeAt)
        showBanner("已切换并记住音源：\(alternate.sourceLabel)")
    }

    public func rematchCurrentTrack() {
        guard let track = currentTrack else { return }
        let resumeAt = currentTime
        store.clearRememberedSource(for: track)
        store.removeAutoCache(for: track)
        startCurrentTrack(autoplay: true, resumeAt: resumeAt)
        showBanner("正在重新匹配原版音源…")
    }

    // MARK: - Unified Private FM Mode (No Separate Screen)

    public func togglePrivateFM() {
        KinoHaptics.shared.selection()
        invalidatePreloadedNext()
        if isPrivateFM {
            stopRadioRequests()
            isPrivateFM = false
            if !savedStandardQueue.isEmpty {
                queue = savedStandardQueue
                currentIndex = max(0, min(savedStandardIndex, queue.count - 1))
                syncUpcomingIndices(resetShuffleHistory: true)
                startCurrentTrack(autoplay: true)
            }
            showBanner("已切回标准播放")
        } else {
            startRadio(radioMode)
        }
    }

    private func stopRadioRequests() {
        radioRevision &+= 1
        fmPrefetchTask?.cancel()
        fmPrefetchTask = nil
        radioStarting = false
    }

    func startRadio(_ mode: RadioPreference) {
        stopRadioRequests()
        if !isPrivateFM {
            savedStandardQueue = queue
            savedStandardIndex = currentIndex
        }
        radioStarting = true
        showBanner(mode.rawValue)
        fmPrefetchTask = Task { [weak self] in
            guard let self else { return }
            let tracks = await self.radioBatch(mode: mode, initial: true)
            guard !Task.isCancelled else { return }
            self.fmPrefetchTask = nil
            self.radioStarting = false
            guard !tracks.isEmpty else {
                self.showBanner(mode == .familiar ? "先收藏或播放几首喜欢的歌" : "暂时没有新曲目，请稍后重试")
                return
            }
            self.radioMode = mode
            self.isPrivateFM = true
            UserDefaults.standard.set(mode.rawValue, forKey: "music.radio.mode")
            self.play(tracks: tracks, exitFM: false)
        }
    }

    public func dislikeCurrentFMTrack() {
        guard let track = currentTrack else { return }
        KinoHaptics.shared.tap()
        if track.sourceKind == .netease {
            Task { await netease.reportFMTrash(trackSourceID: track.sourceID) }
        }
        radioDislikes.insert(track.normalizedSearchKey)
        showBanner("已标记不喜欢，切下一首")
        nextTrack(userInitiated: true)
    }

    private func radioBatch(mode: RadioPreference, initial: Bool) async -> [MusicTrack] {
        let history = store.historyTracks
        let recent = Set(history.prefix(mode == .explore ? 100 : 30).map(\.normalizedSearchKey))
        var seen = Set(queue.suffix(initial ? 0 : 80).map(\.normalizedSearchKey))
        if let currentTrack { seen.insert(currentTrack.normalizedSearchKey) }
        var pool: [MusicTrack] = []
        switch mode {
        case .familiar:
            pool = store.favoriteTracks + history
            if let id = netease.userPlaylists.first(where: { $0.isLikedCollection })?.remoteID,
               let liked = await fetchPlaylistTracksSWR(playlistID: id) {
                pool += liked
            }
            pool.shuffle()
        case .apple:
            pool = (try? await appleCatalog.fetchTopSongs(storefront: store.config.appleStorefront, limit: 50))?.shuffled() ?? []
        case .mix, .explore:
            if mode == .mix {
                pool = (try? await netease.fetchPersonalFM()) ?? []
                pool += discoverDailyTracks.shuffled().prefix(6)
            }
            if mode == .explore || !pool.contains(where: { !recent.contains($0.normalizedSearchKey) && !seen.contains($0.normalizedSearchKey) }) {
                async let apple = try? appleCatalog.fetchTopSongs(storefront: store.config.appleStorefront, limit: 50)
                var lists = recommendedLists
                if lists.isEmpty { lists = (try? await netease.recommendedPlaylists()) ?? [] }
                if let id = lists.randomElement()?.remoteID, let tracks = await fetchPlaylistTracksSWR(playlistID: id) {
                    pool += tracks.shuffled().prefix(25)
                }
                if pool.count < 10 {
                    let chart = ["3779629", "19723756", "3778678"].randomElement() ?? "3779629"
                    pool += (try? await netease.fetchOfficialChartTracks(chartPlaylistID: chart, limit: 50)) ?? []
                }
                let appleTracks = await apple ?? []
                pool += appleTracks
                pool.shuffle()
            }
        }
        seen.formUnion(radioDislikes)
        let available = pool.filter { seen.insert($0.normalizedSearchKey).inserted }
        let fresh = available.filter { !recent.contains($0.normalizedSearchKey) }
        return Array((fresh.isEmpty || mode == .familiar ? available : fresh).prefix(12))
    }

    private func fetchAndAdvanceFM() async {
        guard isPrivateFM, !radioStarting else { return }
        let index = currentIndex
        let revision = radioRevision
        prefetchPrivateFMBatchIfNeeded()
        await fmPrefetchTask?.value
        guard revision == radioRevision, isPrivateFM, !radioStarting, currentIndex == index else { return }
        if queue.indices.contains(index + 1) {
            advanceToIndex(index + 1, microCrossfade: false)
        } else {
            showBanner("这批歌已听完，试试其他 FM 模式")
        }
    }

    private func prefetchPrivateFMBatchIfNeeded() {
        guard isPrivateFM, fmPrefetchTask == nil else { return }
        fmPrefetchTask = Task { [weak self] in
            guard let self else { return }
            let more = await self.radioBatch(mode: self.radioMode, initial: false)
            guard !Task.isCancelled, self.isPrivateFM else { return }
            self.fmPrefetchTask = nil
            self.queue.append(contentsOf: more)
            if !more.isEmpty { self.prewarmAdjacentArtwork() }
        }
    }

    // MARK: - Like, Queue Management, Download & Sleep Timer

    public func toggleLikeCurrentTrack() {
        guard let track = currentTrack else { return }
        KinoHaptics.shared.tap()
        let nowLiked = store.toggleFavorite(track)
        MPRemoteCommandCenter.shared().likeCommand.isActive = nowLiked
        objectWillChange.send()
        showBanner(nowLiked ? "已加入红心歌单" : "已移出红心歌单")
    }

    public func removeFromQueue(at offsets: IndexSet) {
        let removedCurrent = offsets.contains(currentIndex)
        for idx in offsets.sorted(by: >) {
            guard queue.indices.contains(idx) else { continue }
            queue.remove(at: idx)
            if idx < currentIndex {
                currentIndex -= 1
            }
        }
        if queue.isEmpty {
            isPrivateFM = false
            savedStandardQueue = []
            pause()
            playGeneration &+= 1
            cancelAllInFlightTrackTasks(stopPlayer: true)
            invalidatePreloadedNext()
            syncUpcomingIndices(resetShuffleHistory: true)
            dismissVideoResumePrompt()
            if !videoOwnsNowPlaying { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
            currentTime = 0
            duration = 0
            currentIndex = 0
            lyrics = .empty
        } else if removedCurrent {
            currentIndex = min(currentIndex, queue.count - 1)
            invalidatePreloadedNext()
            syncUpcomingIndices()
            startCurrentTrack(autoplay: isPlaying)
        } else {
            invalidatePreloadedNext()
            syncUpcomingIndices()
        }
        persistSnapshot()
    }

    public func moveQueueItems(from source: IndexSet, to destination: Int) {
        let currentID = currentTrack?.id
        queue.move(fromOffsets: source, toOffset: destination)
        if let cid = currentID, let newIdx = queue.firstIndex(where: { $0.id == cid }) {
            currentIndex = newIdx
        }
        invalidatePreloadedNext()
        syncUpcomingIndices()
        persistSnapshot()
    }

    public func selectQueueIndex(_ idx: Int) {
        scheduleTrackSwitch(to: idx, debounced: true)
    }

    public func downloadCurrentTrack() {
        guard let track = currentTrack, !isDownloadingCurrent else { return }
        if store.isDownloaded(track) {
            showBanner("该曲目已离线下载")
            return
        }
        let playing = currentResolution
        isDownloadingCurrent = true
        Task {
            defer { isDownloadingCurrent = false }
            let res: MusicStreamResolution?
            if let playing, !playing.url.isFileURL {
                res = playing
            } else {
                if track.sourceKind == .localFile {
                    showBanner("该曲目已保存在本机")
                    return
                }
                do {
                    if try await store.promoteAutoCache(track) != nil {
                        showBanner("已离线保存：\(track.title)")
                        return
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                }
                let excluded = Set([playing?.url.absoluteString, store.localPlayableURL(for: track)?.absoluteString].compactMap { $0 })
                res = await router.resolvePlayableStream(for: track, quality: store.config.preferredQuality, excludingURLs: excluded)
            }
            if res?.isTrial == true {
                showBanner("当前为试听片段，请切换到完整音源后下载")
                return
            }
            guard let resolved = res, !resolved.url.isFileURL else {
                showBanner("当前曲目无可下载流")
                return
            }
            do {
                _ = try await store.saveDownloadedTrack(track, from: resolved.url, headers: resolved.headers)
                showBanner("已离线下载：\(track.title)")
            } catch {
                showBanner("下载失败：\(error.localizedDescription)")
            }
        }
    }

    public func setSleepTimer(minutes: Int?) {
        sleepTimerTask?.cancel()
        sleepTimerRemainingMinutes = minutes
        guard let minutes, minutes > 0 else {
            showBanner("已关闭定时停止")
            return
        }
        showBanner("\(minutes) 分钟后自动暂停")
        sleepTimerTask = Task { [weak self] in
            var remaining = minutes
            while remaining > 0 {
                try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
                if Task.isCancelled { return }
                remaining -= 1
                self?.sleepTimerRemainingMinutes = remaining > 0 ? remaining : nil
            }
            if !Task.isCancelled {
                self?.pause()
                self?.showBanner("定时已到，播放已暂停")
            }
        }
    }

    // MARK: - Internal Playback Resolution, Pre-Caching & Apple Music Crossfade Engine

    private func startCurrentTrack(autoplay: Bool, resumeAt: TimeInterval = 0) {
        guard let track = currentTrack else { return }
        playGeneration &+= 1
        let gen = playGeneration
        currentResolution = nil
        cancelAllInFlightTrackTasks(stopPlayer: true)
        invalidatePreloadedNext()

        seekGeneration &+= 1
        pendingSeekTarget = nil
        clock.scrubbingTime = nil
        failedStreamURLsForCurrentTrack.removeAll()
        failoverAttemptsForCurrentTrack = 0

        isBuffering = true
        isPlaying = autoplay
        currentTime = resumeAt
        livePlaybackTime = resumeAt
        duration = track.duration
        lastReportedNowPlayingDuration = track.duration
        lyrics = .empty
        lyricTimeOffset = store.lyricOffset(for: track.id)
        activeSourceLabel = track.sourceLabel
        activeQualityLabel = track.qualityTag ?? store.config.preferredQuality.shortBadge

        if autoplay {
            beginTrackTransitionBackgroundTask()
        }

        // Immediately clear stale Lock Screen / Dynamic Island cover, then kick off parallel metadata & resolution.
        syncUpcomingIndices()
        clearNowPlayingForTrackSwitch(track)
        beginTrackWork(track, autoplay: autoplay, resumeAt: resumeAt, generation: gen)
    }

    private func resolveAndMountTrack(_ track: MusicTrack, autoplay: Bool, resumeAt: TimeInterval, generation: UInt64? = nil) {
        resolveTask?.cancel()
        resolveTimeoutTask?.cancel()
        let gen = generation ?? playGeneration
        let excluded = failedStreamURLsForCurrentTrack

        // Hard 9.5s upper bound so a hung plugin or dead network can never leave the spinner stuck forever.
        resolveTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 9_500_000_000)
            guard !Task.isCancelled, let self, self.playGeneration == gen else { return }
            self.resolveTask?.cancel()
            self.resolveTask = nil
            if excluded.isEmpty, let url = self.store.localPlayableURL(for: track) {
                self.currentResolution = MusicStreamResolution(url: url, qualityLabel: "缓存回退", sourceLabel: "自动缓存")
                self.activeQualityLabel = "缓存回退"
                self.activeSourceLabel = "自动缓存"
                self.mountAVPlayer(url: url, headers: [:], autoplay: autoplay, resumeAt: self.currentTime)
                self.showBanner("网络超时，已改用本机缓存")
                return
            }
            self.isBuffering = false
            self.isPlaying = false
            self.endTrackTransitionBackgroundTask()
            self.updateNowPlayingInfo()
            self.showBanner("音源解析超时，下滑抽屉可手动换源")
        }

        resolveTask = Task { [weak self] in
            guard let self else { return }
            let resolved = await self.router.resolvePlayableStream(
                for: track,
                quality: self.store.config.preferredQuality,
                excludingURLs: excluded
            )
            if Task.isCancelled || self.playGeneration != gen || self.currentTrack?.id != track.id { return }
            self.resolveTask = nil
            self.resolveTimeoutTask?.cancel()
            self.resolveTimeoutTask = nil

            guard let resolved else {
                self.isBuffering = false
                self.isPlaying = false
                self.endTrackTransitionBackgroundTask()
                self.updateNowPlayingInfo()
                self.showBanner("未找到可用音源，下滑抽屉可手动换源")
                return
            }

            self.currentResolution = resolved
            self.activeQualityLabel = resolved.qualityLabel
            self.activeSourceLabel = resolved.sourceLabel

            // Upgrade missing or low-res artwork from matched studio source so UI sleeve & Lock Screen stay >= 600x600 sharp.
            if let matchedArt = MusicArtworkURLNormalizer.upgradeToHD(resolved.matchedTrack?.artworkURL),
               self.queue.indices.contains(self.currentIndex),
               self.queue[self.currentIndex].id == track.id,
               MusicArtworkURLNormalizer.shouldUpgrade(existing: self.queue[self.currentIndex].artworkURL, with: matchedArt) {
                self.queue[self.currentIndex].artworkURL = matchedArt
                self.hdArtworkCache[track.normalizedSearchKey] = matchedArt
                self.store.updateTrackArtwork(trackID: track.id, artworkURL: matchedArt)
                self.refreshNowPlayingArtwork(for: self.queue[self.currentIndex], generation: gen)
            }

            // Refine lyrics if initial parallel lookup hasn't yielded full lyrics yet
            if !self.lyrics.isSubstantial, let matched = resolved.matchedTrack {
                let matchedNcmID = matched.sourceKind == .netease ? matched.sourceID : nil
                self.loadLyrics(for: track, matchedNeteaseID: matchedNcmID, matchedTrack: matched, generation: gen)
            }

            // A seek may originate from the Lock Screen before resolution finishes.
            let position = self.currentTime.isFinite ? self.currentTime : resumeAt
            self.mountAVPlayer(url: resolved.url, headers: resolved.headers, autoplay: autoplay, resumeAt: position)

            self.schedulePreload(for: track, resolved: resolved, generation: gen)
        }
    }

    private func schedulePreload(for track: MusicTrack, resolved: MusicStreamResolution, generation gen: UInt64) {
        cacheTask?.cancel()
        cacheTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 2_500_000_000) } catch { return }
            guard let self, self.playGeneration == gen else { return }
            if self.isPlaying && !self.isBuffering { self.prepareNextTrackIfNeeded() }

            // Keep bulk downloads off the startup path on slow links.
            do { try await Task.sleep(nanoseconds: 6_000_000_000) } catch { return }
            guard self.playGeneration == gen, self.isPlaying, !self.isBuffering else { return }
            self.prepareNextTrackIfNeeded()
            if !resolved.isTrial && !resolved.url.isFileURL {
                self.store.cacheStreamInBackground(track: track, url: resolved.url, headers: resolved.headers)
            }
        }
    }

    private func makePlayerItem(url: URL, headers: [String: String], bufferDuration: TimeInterval) -> AVPlayerItem {
        // Only enable precise duration scanning on local files; remote HTTP FLAC/MP3 streams start faster
        // over a single byte-0 Range connection without multi-connection tail scanning.
        var options: [String: Any] = [AVURLAssetPreferPreciseDurationAndTimingKey: url.isFileURL]
        if !url.isFileURL && !headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }
        let asset = AVURLAsset(url: url, options: options)
        sound.startItem()
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .spectral
        item.preferredForwardBufferDuration = bufferDuration
        return item
    }

    private func mountAVPlayer(url: URL, headers: [String: String], autoplay: Bool, resumeAt: TimeInterval) {
        teardownObservers()
        activateAudioSession()

        let item = makePlayerItem(url: url, headers: headers, bufferDuration: 2.0)

        if let existing = player {
            teardownCurrentItem(existing.currentItem)
            existing.volume = 1.0
            existing.replaceCurrentItem(with: item)
        } else {
            let p = AVPlayer(playerItem: item)
            p.automaticallyWaitsToMinimizeStalling = true
            if #available(iOS 15.0, *) {
                // Keep audio playing in background even for MP4/M4A streams carrying a video/cover track.
                p.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
            }
            p.volume = 1.0
            player = p
        }

        if resumeAt > 0.5 {
            seekGeneration &+= 1
            let gen = seekGeneration
            pendingSeekTarget = resumeAt
            pendingSeekStartedAt = Date()
            let cm = CMTime(seconds: resumeAt, preferredTimescale: 600)
            player?.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                Task { @MainActor [weak self] in
                    guard let self, self.seekGeneration == gen else { return }
                    self.pendingSeekTarget = nil
                    if finished, let actual = self.player?.currentTime() {
                        let actualSec = CMTimeGetSeconds(actual)
                        if actualSec.isFinite && actualSec >= 0 {
                            self.livePlaybackTime = actualSec
                            self.currentTime = actualSec
                        }
                    }
                    self.clock.seekRevision &+= 1
                }
            }
        }

        attachObservers(to: item)

        if autoplay {
            player?.playImmediately(atRate: playbackRate)
            isPlaying = true
            isBuffering = !url.isFileURL && (player?.timeControlStatus != .playing)
            if !url.isFileURL {
                armStartupWatchdog(for: item, expectedTrackID: currentTrack?.id, expectedURL: url)
            }
        } else {
            isPlaying = false
            isBuffering = false
        }
        updateNowPlayingInfo()
    }

    /// Fails over automatically if a remote CDN URL stalls silently for > 7.5s without advancing.
    private func armStartupWatchdog(for item: AVPlayerItem, expectedTrackID: String?, expectedURL: URL) {
        startupWatchdogTask?.cancel()
        let gen = playGeneration
        let startTimeAtArm = currentTime
        startupWatchdogTask = Task { [weak self, weak item] in
            try? await Task.sleep(nanoseconds: 7_500_000_000)
            guard !Task.isCancelled, let self, let item, self.playGeneration == gen else { return }
            guard self.currentTrack?.id == expectedTrackID,
                  self.player?.currentItem === item,
                  self.currentResolution?.url == expectedURL else { return }
            let playingAndAdvancing = (self.player?.timeControlStatus == .playing && self.currentTime > startTimeAtArm + 0.08)
            if !playingAndAdvancing {
                self.handleCurrentItemFailure(expectedGeneration: gen)
            }
        }
    }

    // MARK: - Next-Track Pre-Resolution (Zero Standby AVPlayer Leak)

    private func invalidatePreloadedNext() {
        preloadNextTask?.cancel()
        preloadNextTask = nil
        preloadedForTrackID = nil
        preloadRetryAfter = .distantPast
        preloadedNextSlot = nil
        if isNextTrackPreloaded { isNextTrackPreloaded = false }
    }

    private func prepareNextTrackIfNeeded() {
        guard playbackMode != .singleLoop,
              let nextTrack = nextPreviewTrack,
              nextTrack.id != currentTrack?.id else { return }

        if let existing = preloadedNextSlot, existing.track.id == nextTrack.id, existing.isFresh { return }
        guard preloadedForTrackID != nextTrack.id, Date() >= preloadRetryAfter else { return }

        invalidatePreloadedNext()
        preloadedForTrackID = nextTrack.id
        let quality = store.config.preferredQuality
        preloadNextTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            async let lyrics = self.fetchBestLyricsDocument(for: nextTrack, matchedNeteaseID: nil, matchedTrack: nil)
            let result = await self.router.resolvePlayableStream(for: nextTrack, quality: quality)
            guard !Task.isCancelled, self.preloadedForTrackID == nextTrack.id else { return }
            self.preloadedForTrackID = nil
            guard self.nextPreviewTrack?.id == nextTrack.id else { return }
            guard let resolved = result else {
                // A failed lookup near the end must not be restarted on every clock tick.
                self.preloadRetryAfter = Date().addingTimeInterval(5)
                return
            }
            // The stream is usable immediately, even when the lyric server is slow.
            self.preloadedNextSlot = PreloadedNextSlot(track: nextTrack, resolution: resolved,
                                                       lyrics: .empty, resolvedAt: Date())
            self.isNextTrackPreloaded = true
            if let match = MusicArtworkURLNormalizer.upgradeToHD(resolved.matchedTrack?.artworkURL),
               MusicArtworkURLNormalizer.shouldUpgrade(existing: nextTrack.artworkURL, with: match) {
                self.prewarmAdjacentArtwork()
            }
            let document = await lyrics
            guard !Task.isCancelled, self.preloadedNextSlot?.track.id == nextTrack.id else { return }
            self.preloadedNextSlot?.lyrics = document
        }
    }

    // MARK: - Apple Music Equal-Power Crossfade Transition

    private func triggerAutoCrossfadeIfReady(remaining: TimeInterval) {
        let fadeSec = store.config.effectiveCrossfadeSeconds
        guard fadeSec >= 1.0,
              playbackMode != .singleLoop,
              !isCrossfading,
              isPlaying,
              duration > fadeSec + 8.0,
              remaining <= fadeSec,
              remaining > 0.15,
              let targetIdx = upcomingNextIndex,
              queue.indices.contains(targetIdx),
              let slot = preloadedNextSlot,
              slot.track.id == queue[targetIdx].id,
              slot.isFresh else {
            return
        }

        if playbackMode == .shuffle {
            shuffleHistoryIndices.append(currentIndex)
            if shuffleHistoryIndices.count > 40 {
                shuffleHistoryIndices.removeFirst()
            }
            preselectedShuffleNextIndex = nil
        }

        currentIndex = targetIdx
        syncUpcomingIndices()
        invalidatePreloadedNext()
        promotePreloadedSlot(slot, crossfadeDuration: min(fadeSec, remaining))
    }

    private func promotePreloadedSlot(_ slot: PreloadedNextSlot, crossfadeDuration: TimeInterval) {
        playGeneration &+= 1
        let gen = playGeneration
        cancelAllInFlightTrackTasks(stopPlayer: crossfadeDuration < 0.15)

        failedStreamURLsForCurrentTrack.removeAll()
        failoverAttemptsForCurrentTrack = 0
        currentResolution = slot.resolution
        activeQualityLabel = slot.resolution.qualityLabel
        activeSourceLabel = slot.resolution.sourceLabel

        let track = slot.track
        seekGeneration &+= 1
        pendingSeekTarget = nil
        clock.scrubbingTime = nil
        currentTime = 0
        livePlaybackTime = 0
        duration = track.duration
        lastReportedNowPlayingDuration = duration
        beginTrackTransitionBackgroundTask()
        lyricTimeOffset = store.lyricOffset(for: track.id)

        if slot.lyrics.isSubstantial || !slot.lyrics.lines.isEmpty {
            lyrics = slot.lyrics
        } else {
            lyrics = .empty
            loadLyrics(for: track, matchedNeteaseID: nil, matchedTrack: slot.resolution.matchedTrack, generation: gen)
        }

        if let matchedArt = MusicArtworkURLNormalizer.upgradeToHD(slot.resolution.matchedTrack?.artworkURL),
           queue.indices.contains(currentIndex),
           queue[currentIndex].id == track.id,
           MusicArtworkURLNormalizer.shouldUpgrade(existing: queue[currentIndex].artworkURL, with: matchedArt) {
            queue[currentIndex].artworkURL = matchedArt
            hdArtworkCache[track.normalizedSearchKey] = matchedArt
            store.updateTrackArtwork(trackID: track.id, artworkURL: matchedArt)
        }

        let promotedTrack = queue.indices.contains(currentIndex) ? queue[currentIndex] : track
        clearNowPlayingForTrackSwitch(promotedTrack)
        refreshNowPlayingArtwork(for: promotedTrack, generation: gen)
        enrichHDArtworkIfNeeded(for: promotedTrack, generation: gen)
        prewarmAdjacentArtwork()
        store.recordHistory(track)
        persistSnapshot()

        if let outgoingPlayer = self.player, crossfadeDuration >= 0.15 {
            teardownObservers()
            activateAudioSession()

            let incomingItem = makePlayerItem(url: slot.resolution.url, headers: slot.resolution.headers, bufferDuration: 3.0)
            let incomingPlayer = AVPlayer(playerItem: incomingItem)
            incomingPlayer.automaticallyWaitsToMinimizeStalling = true
            if #available(iOS 15.0, *) {
                incomingPlayer.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
            }
            self.player = incomingPlayer

            attachObservers(to: incomingItem)

            isCrossfading = true
            fadingOutPlayer = outgoingPlayer
            incomingPlayer.volume = 0.0
            incomingPlayer.playImmediately(atRate: playbackRate)
            isPlaying = true
            isBuffering = !slot.resolution.url.isFileURL && (incomingPlayer.timeControlStatus != .playing)
            if !slot.resolution.url.isFileURL {
                armStartupWatchdog(for: incomingItem, expectedTrackID: track.id, expectedURL: slot.resolution.url)
            }
            updateNowPlayingInfo()

            let steps = max(8, Int((crossfadeDuration * 30.0).rounded()))
            let stepNs = UInt64((crossfadeDuration / Double(steps)) * 1_000_000_000)

            crossfadeTask = Task { [weak self, weak outgoingPlayer, weak incomingPlayer] in
                for step in 1...steps {
                    try? await Task.sleep(nanoseconds: stepNs)
                    if Task.isCancelled { return }
                    let progress = Double(step) / Double(steps)
                    let outGain = Float(cos(progress * .pi * 0.5))
                    let inGain = Float(sin(progress * .pi * 0.5))
                    outgoingPlayer?.volume = outGain
                    incomingPlayer?.volume = inGain
                }
                outgoingPlayer?.pause()
                if let outItem = outgoingPlayer?.currentItem {
                    outItem.cancelPendingSeeks()
                    outItem.audioMix = nil
                    (outItem.asset as? AVURLAsset)?.cancelLoading()
                }
                outgoingPlayer?.replaceCurrentItem(with: nil)
                incomingPlayer?.volume = 1.0
                if let self, !Task.isCancelled {
                    self.fadingOutPlayer = nil
                    self.isCrossfading = false
                }
            }
        } else {
            // Reuse the single primary AVPlayer with full watchdog & observer coverage (0ms search latency, zero player leaks).
            mountAVPlayer(url: slot.resolution.url, headers: slot.resolution.headers, autoplay: true, resumeAt: 0)
        }

        schedulePreload(for: track, resolved: slot.resolution, generation: gen)
    }

    private func cancelActiveCrossfade() {
        crossfadeTask?.cancel()
        crossfadeTask = nil
        if let fading = fadingOutPlayer {
            fading.pause()
            teardownCurrentItem(fading.currentItem)
            fading.replaceCurrentItem(with: nil)
            fadingOutPlayer = nil
        }
        player?.volume = 1.0
        isCrossfading = false
    }

    func setClockConsumer(_ id: UUID, active: Bool) {
        let wasEmpty = clockConsumers.isEmpty
        if active { clockConsumers.insert(id) } else { clockConsumers.remove(id) }
        if wasEmpty != clockConsumers.isEmpty { refreshClockCadence() }
    }

    private var requestedClockInterval: TimeInterval {
        MusicClockCadence.interval(visible: !clockConsumers.isEmpty, background: isAppInBackground,
                                   remaining: duration - livePlaybackTime,
                                   crossfade: store.config.effectiveCrossfadeSeconds)
    }

    private func refreshClockCadence() {
        guard timeObserverToken != nil, let item = player?.currentItem,
              clockInterval != requestedClockInterval else { return }
        installPlaybackClock(for: item)
    }

    private func installPlaybackClock(for item: AVPlayerItem) {
        guard let player, player.currentItem === item else { return }
        clockRevision &+= 1
        let revision = clockRevision
        if let token = timeObserverToken { player.removeTimeObserver(token) }
        let gen = playGeneration
        clockInterval = requestedClockInterval
        let interval = CMTime(seconds: clockInterval, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak item] time in
            MainActor.assumeIsolated {
                guard let self, self.clockRevision == revision, self.playGeneration == gen,
                      let item, self.player?.currentItem === item else { return }
                let sec = CMTimeGetSeconds(time)
                if sec.isFinite && sec >= 0 {
                    if let pending = self.pendingSeekTarget {
                        let settledNearTarget = abs(sec - pending) <= 0.35
                        let timedOut = Date().timeIntervalSince(self.pendingSeekStartedAt) > 2.0
                        if settledNearTarget || timedOut {
                            self.pendingSeekTarget = nil
                            self.livePlaybackTime = sec
                            self.currentTime = sec
                        }
                    } else {
                        self.livePlaybackTime = sec
                        // Throttle SwiftUI @Published clock ticks to <= 1Hz in background to avoid
                        // burning main-thread CPU / UI layout cycles while the screen is off or in another app.
                        if !self.isAppInBackground || abs(sec - self.currentTime) >= 1.0 {
                            self.currentTime = sec
                        }
                    }
                }
                if let dur = self.player?.currentItem?.duration {
                    let d = CMTimeGetSeconds(dur)
                    if d.isFinite && d > 0 {
                        self.duration = d
                        if abs(d - self.lastReportedNowPlayingDuration) > 1.0 {
                            self.lastReportedNowPlayingDuration = d
                            self.updateNowPlayingInfo()
                        }
                    }
                }
                let nowPlaying = (self.player?.timeControlStatus == .playing)
                self.accumulateListeningTimeIfPlaying(nowPlaying)
                if nowPlaying {
                    self.savePeriodicCheckpointIfDue()
                }
                // AVPlayer can report .paused or .waiting while opening a URL, seeking,
                // or failing over. The transport intent stays active until pause/end/error.
                if nowPlaying && sec > 0.08 && self.startupWatchdogTask != nil {
                    self.startupWatchdogTask?.cancel()
                    self.startupWatchdogTask = nil
                }

                // Trigger pre-cache & Apple Music-style crossfade as song approaches its finale
                if nowPlaying && self.isPlaying && self.duration > 15, sec.isFinite {
                    let remaining = self.duration - sec
                    if remaining <= 28 && remaining > 0 && self.preloadedNextSlot?.isFresh != true {
                        self.prepareNextTrackIfNeeded()
                    }
                    if remaining <= self.store.config.effectiveCrossfadeSeconds {
                        self.triggerAutoCrossfadeIfReady(remaining: remaining)
                    }
                }
                if self.clockInterval != self.requestedClockInterval {
                    // Never replace a periodic observer inside its own callback.
                    Task { @MainActor [weak self] in
                        guard let self, self.clockRevision == revision else { return }
                        self.refreshClockCadence()
                    }
                }
            }
        }
    }

    private func attachObservers(to item: AVPlayerItem) {
        guard let player else { return }
        let gen = playGeneration
        installPlaybackClock(for: item)
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            Task { @MainActor [weak self, weak item] in
                guard let self, self.isPlaying, self.playGeneration == gen, let item,
                      self.player?.currentItem === item, !self.isCrossfading else { return }
                self.nextTrack(userInitiated: false)
            }
        }

        failedToEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            Task { @MainActor [weak self, weak item] in
                guard let self, self.playGeneration == gen, let item, self.player?.currentItem === item else { return }
                self.handleCurrentItemFailure(expectedGeneration: gen)
            }
        }

        itemStatusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            let status = observedItem.status
            Task { @MainActor [weak self, weak observedItem] in
                guard let self, self.playGeneration == gen, let observedItem, self.player?.currentItem === observedItem else { return }
                switch status {
                case .readyToPlay:
                    // Attach audio rhythm tap ONLY after AVPlayer has loaded tracks (zero competing HTTP requests).
                    MusicRhythmEngine.shared.attachAudioTap(to: observedItem, sound: self.sound)
                case .failed:
                    self.handleCurrentItemFailure(expectedGeneration: gen)
                default:
                    break
                }
            }
        }

        timeControlStatusObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self, weak item] observedPlayer, _ in
            let controlStatus = observedPlayer.timeControlStatus
            Task { @MainActor [weak self, weak observedPlayer, weak item] in
                guard let self, self.playGeneration == gen, let observedPlayer, self.player === observedPlayer,
                      let item, observedPlayer.currentItem === item,
                      observedPlayer.timeControlStatus == controlStatus else { return }
                let wasBuffering = self.isBuffering
                defer {
                    if wasBuffering != self.isBuffering { self.updateNowPlayingInfo() }
                }
                switch controlStatus {
                case .playing:
                    // Some assets expose tracks after readyToPlay. Retry once playback starts.
                    if item.audioMix == nil {
                        MusicRhythmEngine.shared.attachAudioTap(to: item, sound: self.sound)
                    }
                    self.isBuffering = false
                    self.startupWatchdogTask?.cancel()
                    self.startupWatchdogTask = nil
                    self.endTrackTransitionBackgroundTask()
                case .paused:
                    if !self.isPlaying && self.resolveTask == nil && self.switchDebounceTask == nil {
                        self.isBuffering = false
                    }
                case .waitingToPlayAtSpecifiedRate:
                    if self.isPlaying {
                        self.isBuffering = true
                        if self.startupWatchdogTask == nil,
                           let currentItem = observedPlayer.currentItem,
                           let url = self.currentResolution?.url,
                           !url.isFileURL {
                            self.armStartupWatchdog(for: currentItem, expectedTrackID: self.currentTrack?.id, expectedURL: url)
                        }
                    }
                @unknown default:
                    break
                }
            }
        }
    }

    /// Automatically fails over across CDN mirrors and alternate built-in sources on 403/404, stall, or decode failure.
    private func handleCurrentItemFailure(expectedGeneration: UInt64? = nil) {
        guard isPlaying else { return }
        if let expectedGeneration, expectedGeneration != playGeneration { return }
        guard resolveTask == nil else { return }
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
        guard let track = currentTrack else { return }

        if let currentRes = currentResolution {
            let deadURLStr = currentRes.url.absoluteString
            failedStreamURLsForCurrentTrack.insert(deadURLStr)

            if currentRes.url.isFileURL {
                // Evict any corrupt auto-cached file so the next attempt resolves cleanly online.
                store.removeAutoCache(for: track, matching: currentRes.url)
            } else {
                Task { [pluginRuntime] in
                    await pluginRuntime.invalidateAllCachedURLs(forURL: deadURLStr)
                }
            }

            // Fast-path: immediately switch to an untried backup CDN mirror (e.g. Bilibili backup_url) with zero search delay.
            if let nextMirror = currentRes.backupURLs.first(where: { !failedStreamURLsForCurrentTrack.contains($0.absoluteString) }),
               failoverAttemptsForCurrentTrack < 4 {
                failoverAttemptsForCurrentTrack += 1
                let remaining = currentRes.backupURLs.filter { $0 != nextMirror }
                let promoted = MusicStreamResolution(
                    url: nextMirror,
                    headers: currentRes.headers,
                    qualityLabel: currentRes.qualityLabel,
                    sourceLabel: currentRes.sourceLabel,
                    isTrial: currentRes.isTrial,
                    matchedTrack: currentRes.matchedTrack,
                    backupURLs: remaining
                )
                self.currentResolution = promoted
                self.isBuffering = true
                self.mountAVPlayer(url: promoted.url, headers: promoted.headers, autoplay: true, resumeAt: currentTime)
                return
            }
        }

        if failoverAttemptsForCurrentTrack < 4 {
            teardownObservers()
            player?.pause()
            teardownCurrentItem(player?.currentItem)
            player?.replaceCurrentItem(with: nil)
            failoverAttemptsForCurrentTrack += 1
            isBuffering = true
            updateNowPlayingInfo()
            beginTrackTransitionBackgroundTask()
            resolveAndMountTrack(track, autoplay: true, resumeAt: currentTime, generation: playGeneration)
        } else {
            isBuffering = false
            isPlaying = false
            endTrackTransitionBackgroundTask()
            updateNowPlayingInfo()
            showBanner("当前音源暂不可播，下滑抽屉可手动换源")
        }
    }

    private func teardownObservers() {
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
        clockRevision &+= 1
        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let failedToEndObserver {
            NotificationCenter.default.removeObserver(failedToEndObserver)
            self.failedToEndObserver = nil
        }
        itemStatusObserver?.invalidate()
        itemStatusObserver = nil
        timeControlStatusObserver?.invalidate()
        timeControlStatusObserver = nil
    }

    private func loadLyrics(for track: MusicTrack, matchedNeteaseID: String?, matchedTrack: MusicTrack? = nil, generation: UInt64? = nil) {
        lyricTask?.cancel()
        let gen = generation ?? playGeneration
        let targetTrackID = track.id
        lyricTask = Task { [weak self] in
            guard let self else { return }
            let doc = await self.fetchBestLyricsDocument(
                for: track,
                matchedNeteaseID: matchedNeteaseID,
                matchedTrack: matchedTrack
            )
            if !Task.isCancelled && self.playGeneration == gen && self.currentTrack?.id == targetTrackID && !doc.lines.isEmpty {
                self.lyrics = doc
            }
        }
    }

    private func fetchBestLyricsDocument(
        for track: MusicTrack,
        matchedNeteaseID: String?,
        matchedTrack: MusicTrack?
    ) async -> MusicLyricDocument {
        var fallbackPartial: MusicLyricDocument?

        // 1. If track is NetEase (or matched a genuine NetEase song), try NetEase YRC/LRC first for word-by-word timing
        let neteaseSongID = matchedNeteaseID ?? (track.sourceKind == .netease ? track.sourceID : nil)
        if let songID = neteaseSongID, !Task.isCancelled,
           let doc = try? await self.netease.fetchLyrics(songID: songID),
           !Task.isCancelled {
            if doc.isSubstantial {
                return doc
            }
            if !doc.lines.isEmpty {
                fallbackPartial = doc
            }
        }

        // 2. Fast zero-rate-limit QQ Music direct LRC (complete Simplified Chinese lyrics + translations for Jay Chou & all sources)
        if !Task.isCancelled,
           let qqDoc = await self.pluginRuntime.fetchQQDirectLyrics(for: track),
           !Task.isCancelled {
            if qqDoc.isSubstantial {
                return qqDoc
            }
            if fallbackPartial == nil && !qqDoc.lines.isEmpty {
                fallbackPartial = qqDoc
            }
        }

        // 3. Fallback to NetEase cross-search (for songs only indexed on NetEase)
        if neteaseSongID == nil && !Task.isCancelled {
            let query = "\(track.title) \(track.artists.first ?? "")"
            if let matches = try? await self.netease.searchTracks(keyword: query, limit: 4),
               let best = MusicSourceRouter.pickBestMatch(for: track, in: matches),
               !Task.isCancelled,
               let doc = try? await self.netease.fetchLyrics(songID: best.sourceID),
               !Task.isCancelled {
                if doc.isSubstantial {
                    return doc
                }
                if fallbackPartial == nil && !doc.lines.isEmpty {
                    fallbackPartial = doc
                }
            }
        }

        // 4. Fallback to built-in JOOX / GD Studio lyric endpoint
        guard !Task.isCancelled else { return fallbackPartial ?? .empty }
        let builtinCandidate = (matchedTrack?.sourceKind == .plugin ? matchedTrack : nil)
            ?? (track.sourceKind == .plugin ? track : nil)
        if let builtinCandidate,
           let doc = await self.pluginRuntime.fetchBuiltinLyrics(for: builtinCandidate),
           !Task.isCancelled {
            if doc.isSubstantial || fallbackPartial == nil {
                return doc
            }
        }

        return fallbackPartial ?? .empty
    }

    // MARK: - Audio Session, Interruption Auto-Resume, Lock Screen & Native Dynamic Island

    @discardableResult
    private func activateAudioSession() -> Bool {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        } catch {
            try? session.setCategory(.playback, mode: .default, options: [])
        }
        do {
            try session.setActive(true)
            refreshSoundOutput()
            UIApplication.shared.beginReceivingRemoteControlEvents()
            return true
        } catch {
            return false
        }
        #else
        return true
        #endif
    }

    private func configureAudioSessionObservers() {
        #if os(iOS)
        let nc = NotificationCenter.default
        audioInterruptionObserver = nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let userInfo = notification.userInfo
            let rawType = (userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
            let rawOptions = (userInfo?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
            Task { @MainActor [weak self] in
                guard let self, let rawType, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
                self.handleAudioInterruption(type: type, options: AVAudioSession.InterruptionOptions(rawValue: rawOptions))
            }
        }

        audioRouteChangeObserver = nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let rawReason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
            Task { @MainActor [weak self] in
                self?.refreshSoundOutput()
                guard let self, let rawReason,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
                if reason == .oldDeviceUnavailable && self.isPlaying {
                    self.pause()
                }
            }
        }

        mediaServicesResetObserver = nc.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.listeningTest.cancel(resume: false)
                self.refreshSoundOutput()
                self.configureRemoteCommands()
                if self.isPlaying || self.wasPlayingBeforeInterruption {
                    self.activateAudioSession()
                    self.player?.playImmediately(atRate: self.playbackRate)
                }
                self.updateNowPlayingInfo()
            }
        }
        #endif
    }

    #if os(iOS)
    /// Handles system & third-party audio interruptions (WeChat voice messages, calls, Siri, alarms)
    /// and automatically restores playback once the interruption ends.
    public func handleAudioInterruption(type: AVAudioSession.InterruptionType, options: AVAudioSession.InterruptionOptions) {
        switch type {
        case .began:
            listeningTest.cancel(resume: false)
            interruptionResumeTask?.cancel()
            interruptionResumeTask = nil
            let activelyPlaying = isPlaying || player?.timeControlStatus == .playing || player?.timeControlStatus == .waitingToPlayAtSpecifiedRate
            if activelyPlaying {
                wasPlayingBeforeInterruption = true
                interruptionBeganAt = Date()
            }
            cancelActiveCrossfade()
            if wasPlayingBeforeInterruption {
                resolveTask?.cancel()
                resolveTask = nil
                resolveTimeoutTask?.cancel()
                resolveTimeoutTask = nil
                switchDebounceTask?.cancel()
                switchDebounceTask = nil
                startupWatchdogTask?.cancel()
                startupWatchdogTask = nil
                endTrackTransitionBackgroundTask()
            }
            player?.pause()
            isPlaying = false
            isBuffering = false
            updateNowPlayingInfo()

        case .ended:
            let shouldResumeFlag = options.contains(.shouldResume)
            let elapsed = interruptionBeganAt.map { Date().timeIntervalSince($0) } ?? 999
            // Many messaging apps (e.g. WeChat voice messages / voice playback) deactivate audio without setting `.shouldResume`.
            // Resume automatically whenever iOS sets `.shouldResume` OR a short interruption (< 3 min) interrupted active playback.
            let shouldAutoResume = wasPlayingBeforeInterruption && (shouldResumeFlag || elapsed < 180)
            wasPlayingBeforeInterruption = false
            interruptionBeganAt = nil

            guard shouldAutoResume, currentTrack != nil, !videoOwnsNowPlaying else { return }
            if player?.currentItem == nil || player?.currentItem?.status == .failed {
                startCurrentTrack(autoplay: true, resumeAt: currentTime)
                return
            }
            interruptionResumeTask?.cancel()
            interruptionResumeTask = Task { [weak self] in
                guard let self else { return }
                // Retry briefly in case the interrupting app finishes releasing the audio route 150-500ms after `.ended`.
                for attempt in 0..<4 {
                    if Task.isCancelled { return }
                    if attempt > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(attempt) * 200_000_000)
                        if Task.isCancelled { return }
                    }
                    if self.activateAudioSession() {
                        self.player?.playImmediately(atRate: self.playbackRate)
                        self.isPlaying = true
                        self.updateNowPlayingInfo()
                        return
                    }
                }
            }

        @unknown default:
            break
        }
    }
    #endif

    /// Re-establishes `.playback` audio session and Lock Screen remote controls after a video player
    /// dismisses so video sessions never leave music background playback or Lock Screen cover dead.
    public func restoreAudioSessionAfterVideo() {
        videoOwnsNowPlaying = false
        #if os(iOS)
        guard currentTrack != nil else { return }
        _ = activateAudioSession()
        updateNowPlayingInfo()
        #endif
    }

    /// Synchronously flushes the current playback context (queue, ms position, mode, lyric offset)
    /// to disk for `willResignActive`, `didEnterBackground`, and `willTerminate`.
    public func flushCheckpointNow() {
        if livePlaybackTime.isFinite && livePlaybackTime >= 0 && abs(livePlaybackTime - currentTime) > 0.01 {
            currentTime = livePlaybackTime
        }
        flushListeningMetrics()
        persistSnapshot(synchronously: true)
        if currentTrack != nil {
            updateNowPlayingInfo()
        }
    }

    private func beginTrackTransitionBackgroundTask() {
        #if canImport(UIKit)
        guard trackTransitionBackgroundTaskID == .invalid else { return }
        var taskID: UIBackgroundTaskIdentifier = .invalid
        taskID = UIApplication.shared.beginBackgroundTask(withName: "LgerkinoMusicTrackTransition") { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.trackTransitionBackgroundTaskID == taskID else { return }
                self.endTrackTransitionBackgroundTask()
                self.flushCheckpointNow()
            }
        }
        trackTransitionBackgroundTaskID = taskID
        #endif
    }

    private func endTrackTransitionBackgroundTask() {
        #if canImport(UIKit)
        guard trackTransitionBackgroundTaskID != .invalid else { return }
        let id = trackTransitionBackgroundTaskID
        trackTransitionBackgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
        #endif
    }

    private func handleEnteredBackground() {
        listeningTest.cancel()
        isAppInBackground = true
        refreshClockCadence()
        MusicRhythmEngine.shared.setBackgrounded(true)
        flushCheckpointNow()
    }

    private func handleReturnedToForeground() {
        refreshSoundOutput()
        isAppInBackground = false
        refreshClockCadence()
        MusicRhythmEngine.shared.setBackgrounded(false)
        if let player, let cmTime = player.currentItem?.currentTime() {
            let sec = CMTimeGetSeconds(cmTime)
            if sec.isFinite && sec >= 0 {
                livePlaybackTime = sec
                currentTime = sec
            }
        }
        #if canImport(UIKit)
        if isPlaying { updateNowPlayingInfo() }
        #endif
        prewarmAdjacentArtwork()
    }

    private func configureLifecycleCheckpointing() {
        #if canImport(UIKit)
        isAppInBackground = (UIApplication.shared.applicationState == .background)
        MusicRhythmEngine.shared.setBackgrounded(isAppInBackground)
        let nc = NotificationCenter.default
        let resignObs = nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushCheckpointNow()
            }
        }
        let bgObs = nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleEnteredBackground()
            }
        }
        let fgObs = nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleReturnedToForeground()
            }
        }
        let activeObs = nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.isAppInBackground == true {
                    self?.handleReturnedToForeground()
                }
            }
        }
        let termObs = nc.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushCheckpointNow()
                self?.endTrackTransitionBackgroundTask()
            }
        }
        let motionObs = nc.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification,
                                       object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.currentTrack != nil else { return }
                self.upcomingPoster = nil
                self.lockArtwork.reset()
                self.updateNowPlayingInfo()
            }
        }
        lifecycleObservers = [resignObs, bgObs, fgObs, activeObs, termObs, motionObs]
        #endif
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.likeCommand.isEnabled = true
        center.likeCommand.localizedTitle = "喜欢"
        center.likeCommand.localizedShortTitle = "喜欢"
        center.likeCommand.isActive = isCurrentTrackLiked

        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)
        center.likeCommand.removeTarget(nil)

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.activateAudioSession()
                if !self.isPlaying { self.togglePlayPause() }
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.pause()
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.activateAudioSession()
                self.togglePlayPause()
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.nextTrack(userInitiated: true)
            }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.previousTrack()
            }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            if let posEvent = event as? MPChangePlaybackPositionCommandEvent {
                Task { @MainActor in
                    self?.seek(to: posEvent.positionTime)
                }
                return .success
            }
            return .commandFailed
        }
        center.likeCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.toggleLikeCurrentTrack()
            }
            return .success
        }
    }

    /// Keeps iOS/iPadOS 26 Lock Screen animated artwork aligned with the active Paper / Obsidian theme.
    public func syncLockScreenTheme(isDark: Bool) {
        #if canImport(UIKit)
        guard animatedArtworkThemeIsDark != isDark else { return }
        animatedArtworkThemeIsDark = isDark
        upcomingPoster = nil
        lockArtwork.reset()
        if currentArtworkImage != nil { updateNowPlayingInfo() }
        if isPlaying { prewarmAdjacentArtwork(deferNetwork: true) }
        #endif
    }

    private func updateNowPlayingInfo(skipArtwork: Bool = false) {
        guard !videoOwnsNowPlaying, let track = currentTrack else { return }
        let resolvedDuration = max(duration, track.duration)
        let reportedElapsed = isAppInBackground ? livePlaybackTime : currentTime
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artistDisplay,
            MPMediaItemPropertyAlbumTitle: track.album.isEmpty ? track.artistDisplay : track.album,
            MPMediaItemPropertyPlaybackDuration: resolvedDuration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: reportedElapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying && !isBuffering ? Double(playbackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(playbackRate),
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false
        ]

        #if canImport(UIKit)
        if !skipArtwork, cachedArtworkTrackID == track.id, let artwork = cachedNowPlayingArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
            if #available(iOS 26.0, *), !UIAccessibility.isReduceMotionEnabled, let image = cachedArtworkImage {
                if isPlaying {
                    lockArtwork.prepare(image, dark: animatedArtworkThemeIsDark) { [weak self] in
                        self?.updateNowPlayingInfo()
                    }
                }
                lockArtwork.apply(to: &info)
            }
        }
        #endif

        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
        MPRemoteCommandCenter.shared().likeCommand.isActive = isCurrentTrackLiked
    }

    private func refreshNowPlayingArtwork(for track: MusicTrack, generation: UInt64? = nil) {
        #if canImport(UIKit)
        if cachedArtworkTrackID == track.id, cachedArtworkURL == track.artworkURL,
           cachedNowPlayingArtwork != nil, cachedArtworkIsHD1024 { return }

        let gen = generation ?? playGeneration
        artworkTask?.cancel()
        let raw = track.artworkURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalized = Self.normalizedHTTPSURLString(raw)
        let local = store.localPlayableURL(for: track)
        // Retain the current track's existing cover if an HD upgrade fails.
        let memory = normalized.isEmpty ? nil :
            (KinoImageCache.shared.memoryCachedImage(for: normalized, maxPixelSize: 1024)
             ?? KinoImageCache.shared.memoryCachedImage(for: normalized, maxPixelSize: 480)
             ?? KinoImageCache.shared.memoryCachedImage(for: raw, maxPixelSize: 480))

        artworkTask = Task { [weak self] in
            if let memory {
                let full = max(memory.size.width, memory.size.height) * memory.scale >= 900
                await self?.installArtwork(memory, for: track, generation: gen, final: full)
                if full || Task.isCancelled { return }
            }
            guard let image = await Self.fetchArtworkImage(urlString: normalized, fallbackRawURL: raw, localFileURL: local),
                  !Task.isCancelled else { return }
            if image === memory { return }
            await self?.installArtwork(image, for: track, generation: gen, final: true)
        }
        #endif
    }

    #if canImport(UIKit)
    private func installArtwork(_ image: UIImage, for track: MusicTrack, generation: UInt64, final: Bool) async {
        guard !Task.isCancelled else { return }
        let dark = animatedArtworkThemeIsDark
        let aspects: [MusicAnimatedArtworkAspect]
        if #available(iOS 26.0, *), isPlaying, !videoOwnsNowPlaying, !UIAccessibility.isReduceMotionEnabled {
            aspects = MusicLockScreenArtwork.supported
        } else {
            aspects = []
        }
        let (artwork, poster) = await Task.detached(priority: .userInitiated) {
            let square = Self.makeNowPlayingArtwork(from: image)
            let poster = aspects.isEmpty ? nil : MusicPoster(image: image, dark: dark, aspects: aspects)
            return (square, poster)
        }.value
        guard !Task.isCancelled, playGeneration == generation, currentTrack?.id == track.id,
              currentTrack?.artworkURL == track.artworkURL else { return }
        if #available(iOS 26.0, *), let poster, dark == animatedArtworkThemeIsDark,
           isPlaying, !videoOwnsNowPlaying, !UIAccessibility.isReduceMotionEnabled {
            lockArtwork.install(poster, aspects: aspects)
        } else {
            lockArtwork.reset()
        }
        cachedArtworkTrackID = track.id
        cachedArtworkURL = track.artworkURL
        cachedNowPlayingArtwork = artwork
        cachedArtworkImage = image
        cachedArtworkIsHD1024 = final
        artworkRevision &+= 1
        updateNowPlayingInfo()
    }
    #endif

    // Mirror the artwork upgrade made by promotePreloadedSlot, without
    // mutating the actual queue until the resolved song is selected.
    private var predictedArtworkTrack: MusicTrack? {
        guard var next = nextPreviewTrack else { return nil }
        if let slot = preloadedNextSlot, slot.isFresh, slot.track.id == next.id,
           let match = MusicArtworkURLNormalizer.upgradeToHD(slot.resolution.matchedTrack?.artworkURL),
           MusicArtworkURLNormalizer.shouldUpgrade(existing: next.artworkURL, with: match) {
            next.artworkURL = match
        }
        return next
    }

    private func prewarmAdjacentArtwork(deferNetwork: Bool = false) {
        #if canImport(UIKit)
        prewarmTask?.cancel()
        let next = predictedArtworkTrack
        let background = isAppInBackground
        let previous = background ? nil : previousPreviewTrack?.artworkURL
        let dark = animatedArtworkThemeIsDark
        let process = ProcessInfo.processInfo
        let aspects: [MusicAnimatedArtworkAspect]
        if #available(iOS 26.0, *), isPlaying, !videoOwnsNowPlaying, playbackMode != .singleLoop,
           !UIAccessibility.isReduceMotionEnabled, !process.isLowPowerModeEnabled,
           process.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue {
            aspects = MusicLockScreenArtwork.supported
        } else {
            aspects = []
        }
        guard !background || !aspects.isEmpty else { return }
        let local = next.flatMap { store.localPlayableURL(for: $0) }
        let generation = playGeneration
        let alreadyPrepared = next.map { upcomingPoster?.matches($0, dark: dark) == true } ?? false
        if !alreadyPrepared { upcomingPoster = nil }
        prewarmTask = Task(priority: .utility) { [weak self] in
            if let next, !alreadyPrepared, !Task.isCancelled {
                let normalized = Self.normalizedHTTPSURLString(next.artworkURL ?? "")
                let image: UIImage?
                if let resident = KinoImageCache.shared.memoryCachedImage(for: normalized, maxPixelSize: 1024) {
                    image = resident
                } else if !normalized.isEmpty {
                    if deferNetwork {
                        do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
                    }
                    image = await KinoImageCache.shared.loadImage(from: normalized, maxPixelSize: 1024, isPrefetch: true)
                } else if local != nil && !aspects.isEmpty {
                    image = await Self.fetchArtworkImage(urlString: "", fallbackRawURL: "", localFileURL: local)
                } else {
                    image = nil
                }
                if !Task.isCancelled, let image, let preferred = aspects.first {
                    let (poster, square) = await Task.detached(priority: .utility) {
                        (MusicPoster(image: image, dark: dark, aspects: aspects), Self.makeNowPlayingArtwork(from: image))
                    }.value
                    guard !Task.isCancelled, let self, self.playGeneration == generation,
                          self.predictedArtworkTrack?.id == next.id, self.predictedArtworkTrack?.artworkURL == next.artworkURL,
                          self.animatedArtworkThemeIsDark == dark, self.isPlaying,
                          !self.videoOwnsNowPlaying, !UIAccessibility.isReduceMotionEnabled else { return }
                    self.upcomingPoster = UpcomingPoster(trackID: next.id, rawURL: next.artworkURL,
                                                        poster: poster, square: square)
                    if await poster.movie(preferred) == nil, !Task.isCancelled {
                        // The current artwork may have preempted this early warm-up.
                        // Retry behind it, only while the prediction is still valid.
                        guard self.isPlaying, !self.videoOwnsNowPlaying, self.playGeneration == generation,
                              self.upcomingPoster?.poster.key == poster.key else { return }
                        _ = await poster.movie(preferred)
                    }
                }
            }
            if let previous, !Task.isCancelled, !previous.isEmpty, self?.isAppInBackground == false {
                if deferNetwork {
                    do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
                }
                _ = await KinoImageCache.shared.loadImage(from: Self.normalizedHTTPSURLString(previous),
                                                          maxPixelSize: 1024, isPrefetch: true)
            }
        }
        #endif
    }

    /// Non-blocking HD (>= 600x600) studio album cover enrichment for low-res or non-square sources
    /// (e.g. Kuwo <= 500px, Bilibili thumbnails, or tracks without artwork).
    private func enrichHDArtworkIfNeeded(for track: MusicTrack, generation: UInt64? = nil) {
        artworkEnrichTask?.cancel()
        artworkEnrichTask = nil

        guard MusicArtworkURLNormalizer.needsHDEnrichment(track.artworkURL) else { return }

        let gen = generation ?? playGeneration
        let searchKey = track.normalizedSearchKey
        let targetTrackID = track.id

        if let cachedHD = hdArtworkCache[searchKey],
           MusicArtworkURLNormalizer.shouldUpgrade(existing: track.artworkURL, with: cachedHD) {
            applyUpgradedArtwork(cachedHD, toTrackID: targetTrackID, generation: gen)
            return
        }

        let query = "\(track.title) \(track.artists.first ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        let storefront = store.config.appleStorefront

        artworkEnrichTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            var foundHD: String?

            // 1. Apple Music iTunes Search returns guaranteed 800x800bb studio square album covers.
            if let appleMatches = try? await self.appleCatalog.searchTracks(keyword: query, country: storefront, limit: 6),
               !Task.isCancelled,
               let best = MusicSourceRouter.pickBestMatch(for: track, in: appleMatches),
               let art = MusicArtworkURLNormalizer.upgradeToHD(best.artworkURL),
               !MusicArtworkURLNormalizer.needsHDEnrichment(art) {
                foundHD = art
            }

            // 2. Fallback to NetEase 800y800 studio album covers (especially strong for Mandopop / indie tracks).
            if foundHD == nil, !Task.isCancelled,
               let ncmMatches = try? await self.netease.searchTracks(keyword: query, limit: 6),
               !Task.isCancelled,
               let best = MusicSourceRouter.pickBestMatch(for: track, in: ncmMatches),
               let art = MusicArtworkURLNormalizer.upgradeToHD(best.artworkURL),
               !MusicArtworkURLNormalizer.needsHDEnrichment(art) {
                foundHD = art
            }

            guard !Task.isCancelled, self.playGeneration == gen, let foundHD else { return }
            self.hdArtworkCache[searchKey] = foundHD
            self.applyUpgradedArtwork(foundHD, toTrackID: targetTrackID, generation: gen)
        }
    }

    private func applyUpgradedArtwork(_ hdURL: String, toTrackID trackID: String, generation: UInt64? = nil) {
        if let generation, generation != playGeneration { return }
        store.updateTrackArtwork(trackID: trackID, artworkURL: hdURL)
        guard queue.indices.contains(currentIndex), queue[currentIndex].id == trackID else { return }
        guard MusicArtworkURLNormalizer.shouldUpgrade(existing: queue[currentIndex].artworkURL, with: hdURL) else { return }
        queue[currentIndex].artworkURL = hdURL
        refreshNowPlayingArtwork(for: queue[currentIndex], generation: generation)
    }

    nonisolated private static func normalizedHTTPSURLString(_ raw: String) -> String {
        MusicArtworkURLNormalizer.upgradeToHD(raw) ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    #if canImport(UIKit)
    nonisolated private static func fetchArtworkImage(
        urlString: String,
        fallbackRawURL: String,
        localFileURL: URL?
    ) async -> UIImage? {
        if !urlString.isEmpty {
            if let img = await KinoImageCache.shared.loadImage(from: urlString, maxPixelSize: 1024) {
                return img
            }
            var candidates: [String] = [urlString]
            if let joox500 = MusicArtworkURLNormalizer.jooxFallback500URL(for: urlString) {
                candidates.append(joox500)
            }
            if !fallbackRawURL.isEmpty && !candidates.contains(fallbackRawURL) {
                candidates.append(fallbackRawURL)
            }
            // Direct clean URLSession fallback (no custom Referer that certain music CDNs reject)
            for candidateStr in candidates where !candidateStr.isEmpty {
                guard !Task.isCancelled else { return nil }
                guard let url = URL(string: candidateStr) else { continue }
                var req = URLRequest(url: url, timeoutInterval: 10)
                req.setValue("image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
                if let (data, resp) = try? await URLSession.shared.data(for: req),
                   let http = resp as? HTTPURLResponse,
                   (200..<300).contains(http.statusCode),
                   let img = UIImage(data: data) {
                    let decoded = img.preparingForDisplay() ?? img
                    KinoImageCache.shared.storeDecodedImage(decoded, rawData: data, for: urlString, maxPixelSize: 1024)
                    if !fallbackRawURL.isEmpty && fallbackRawURL != urlString {
                        KinoImageCache.shared.storeDecodedImage(decoded, rawData: data, for: fallbackRawURL, maxPixelSize: 1024)
                    }
                    return decoded
                }
            }
        }

        // Local audio file embedded ID3 / MP4 artwork fallback
        if !Task.isCancelled, let localFileURL {
            let asset = AVURLAsset(url: localFileURL)
            if let metadata = try? await asset.load(.commonMetadata) {
                for item in metadata where item.commonKey == .commonKeyArtwork {
                    if let data = try? await item.load(.dataValue),
                       let img = UIImage(data: data) {
                        return img
                    }
                }
            }
        }
        return nil
    }

    /// Injects a guaranteed 1024×1024 @1x sRGB opaque `MPMediaItemArtwork` using an on-demand bounds
    /// callback so iOS Lock Screen smoothly expands into Apple Music-style full-screen album artwork
    /// without pre-allocating oversized buffers.
    nonisolated public static func makeNowPlayingArtwork(from image: UIImage) -> MPMediaItemArtwork {
        let canonicalSize = CGSize(width: 1024, height: 1024)
        let master = renderSquareArtwork(from: image, side: 1024)
        return MPMediaItemArtwork(boundsSize: canonicalSize) { requestedSize in
            let maxRequested = max(requestedSize.width, requestedSize.height)
            guard maxRequested.isFinite, maxRequested > 32, maxRequested < 960 else {
                return master
            }
            let clampedSide = min(1024, max(128, maxRequested.rounded()))
            return renderSquareArtwork(from: master, side: clampedSide)
        }
    }

    nonisolated private static func renderSquareArtwork(from image: UIImage, side: CGFloat) -> UIImage {
        let targetSize = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            let srcW = max(1, image.size.width)
            let srcH = max(1, image.size.height)
            let scale = max(targetSize.width / srcW, targetSize.height / srcH)
            let drawW = srcW * scale
            let drawH = srcH * scale
            let origin = CGPoint(x: (targetSize.width - drawW) * 0.5, y: (targetSize.height - drawH) * 0.5)
            image.draw(in: CGRect(origin: origin, size: CGSize(width: drawW, height: drawH)))
        }
    }
    #endif

    private func makeCurrentCheckpoint() -> PlaybackCheckpoint {
        PlaybackCheckpoint(
            queue: queue,
            currentTrackID: currentTrack?.id,
            currentIndex: currentIndex,
            positionSeconds: isAppInBackground ? livePlaybackTime : currentTime,
            durationSeconds: max(duration, currentTrack?.duration ?? 0),
            playbackMode: playbackMode,
            isPrivateFM: isPrivateFM,
            lyricOffset: lyricTimeOffset
        )
    }

    private var nextCheckpointCheck = Date.distantPast
    private func savePeriodicCheckpointIfDue() {
        let now = Date()
        guard !queue.isEmpty, now >= nextCheckpointCheck else { return }
        nextCheckpointCheck = now.addingTimeInterval(1)
        checkpointStore.enqueue(makeCurrentCheckpoint(), minimumInterval: 5)
    }

    private func persistSnapshot(synchronously: Bool = false) {
        let snapshot = makeCurrentCheckpoint()
        store.savePlaybackSnapshot(
            queue: snapshot.queue,
            index: snapshot.currentIndex,
            position: snapshot.positionSeconds,
            isFM: isPrivateFM
        )
        if queue.isEmpty {
            checkpointStore.clear()
        } else if synchronously || isAppInBackground {
            checkpointStore.saveSync(snapshot)
        } else {
            checkpointStore.enqueue(snapshot)
        }
    }

    public func showBanner(_ text: String) {
        bannerTask?.cancel()
        statusBanner = text
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled {
                self?.statusBanner = nil
            }
        }
    }
}
