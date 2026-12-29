import Combine
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Snapshot of live hardware and runtime capabilities displayed inside the Library telemetry card.
public struct DeviceTelemetry: Equatable, Sendable {
    public let deviceCategory: String
    public let systemVersion: String
    public let maxRefreshRate: Int
    public let screenPointsDescription: String
    public let appVersion: String
    public let buildNumber: String
    public let bundleIdentifier: String

    @MainActor
    public static func current() -> DeviceTelemetry {
        let info = Bundle.main.infoDictionary ?? [:]
        let appVersion = (info["CFBundleShortVersionString"] as? String) ?? "1.0.0"
        let buildNumber = (info["CFBundleVersion"] as? String) ?? "5"
        let bundleId = Bundle.main.bundleIdentifier ?? "com.lgerkino.app"

        #if canImport(UIKit)
        let device = UIDevice.current
        let screen = UIScreen.main
        let bounds = screen.bounds
        let width = Int(min(bounds.width, bounds.height).rounded())
        let height = Int(max(bounds.width, bounds.height).rounded())
        let scale = Int(screen.scale.rounded())
        let category = device.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        let maxFPS = screen.maximumFramesPerSecond
        return DeviceTelemetry(
            deviceCategory: category,
            systemVersion: "\(device.systemName) \(device.systemVersion)",
            maxRefreshRate: maxFPS,
            screenPointsDescription: "\(width)×\(height) @\(scale)x",
            appVersion: appVersion,
            buildNumber: buildNumber,
            bundleIdentifier: bundleId
        )
        #else
        return DeviceTelemetry(
            deviceCategory: "iOS",
            systemVersion: "iOS 16+",
            maxRefreshRate: 120,
            screenPointsDescription: "393×852 @3x",
            appVersion: appVersion,
            buildNumber: buildNumber,
            bundleIdentifier: bundleId
        )
        #endif
    }
}

/// Root dependency injection container and shared reactive UI state for Lgerkino.
@MainActor
public final class AppContainer: ObservableObject {
    // Only the navigation shell needs selection events. Broadcasting them through
    // AppContainer invalidates every mounted tab, including hidden grids.
    final class TabSelection: ObservableObject {
        @Published var value: AppTab
        init(_ value: AppTab) { self.value = value }
    }
    let tabSelection: TabSelection
    public var selectedTab: AppTab {
        get { tabSelection.value }
        set { if newValue != tabSelection.value { tabSelection.value = newValue } }
    }
    @Published public var activePlaybackRequest: PlaybackMediaRequest? {
        didSet {
            if oldValue != nil && activePlaybackRequest == nil {
                handleVideoPlayerDismissed()
            }
        }
    }
    @Published public var musicResumePromptTrack: MusicTrack?
    @Published public var activeSite: SiteConfig?
    @Published public var storeRevision: Int = 0
    @Published public private(set) var detailPushDepth: Int = 0
    @Published public private(set) var tabDetailDepths: [AppTab: Int] = [:]

    public var isRootTabBarVisible: Bool {
        (tabDetailDepths[selectedTab] ?? 0) == 0 && detailPushDepth == 0
    }

    @Published public var hapticsEnabled: Bool {
        didSet {
            userDefaults.set(hapticsEnabled, forKey: DefaultsKey.hapticsEnabled)
            KinoHaptics.shared.isEnabled = hapticsEnabled
        }
    }
    @Published public var preferredHoldSpeed: Double {
        didSet {
            userDefaults.set(preferredHoldSpeed, forKey: DefaultsKey.holdSpeed)
        }
    }
    @Published public var autoEnterPiP: Bool {
        didSet {
            userDefaults.set(autoEnterPiP, forKey: DefaultsKey.autoEnterPiP)
        }
    }
    @Published public var rememberSpeedAcrossEpisodes: Bool {
        didSet {
            userDefaults.set(rememberSpeedAcrossEpisodes, forKey: DefaultsKey.rememberSpeed)
        }
    }
    @Published public var autoPlayNextEpisode: Bool {
        didSet {
            userDefaults.set(autoPlayNextEpisode, forKey: DefaultsKey.autoPlayNext)
        }
    }
    @Published public var proMotion120HzEnabled: Bool {
        didSet {
            userDefaults.set(proMotion120HzEnabled, forKey: DefaultsKey.proMotion120Hz)
            ProMotionDisplayPacer.shared.setEnabled(proMotion120HzEnabled)
        }
    }
    @Published public var smartFrameInterpolation60FPS: Bool {
        didSet {
            userDefaults.set(smartFrameInterpolation60FPS, forKey: DefaultsKey.smartFrameInterpolation60FPS)
        }
    }
    @Published public var nativeQualityEnhancement: Bool {
        didSet {
            userDefaults.set(nativeQualityEnhancement, forKey: DefaultsKey.nativeQualityEnhancement)
        }
    }
    @Published public var sdrToHDREnabled: Bool {
        didSet {
            userDefaults.set(sdrToHDREnabled, forKey: DefaultsKey.sdrToHDR)
        }
    }
    @Published public var hdrEnhancementStrength: VideoHDRStrength {
        didSet {
            userDefaults.set(hdrEnhancementStrength.rawValue, forKey: DefaultsKey.hdrStrength)
        }
    }

    public var videoEnhancementConfig: VideoEnhancementConfig {
        VideoEnhancementConfig(
            smoothMotion60FPS: smartFrameInterpolation60FPS,
            nativeQualityEnhancement: nativeQualityEnhancement,
            sdrToHDR: sdrToHDREnabled,
            hdrStrength: hdrEnhancementStrength,
            proMotion120Hz: proMotion120HzEnabled
        )
    }
    @Published public var glassTheme: KinoGlassTheme {
        didSet {
            userDefaults.set(glassTheme.rawValue, forKey: DefaultsKey.glassTheme)
        }
    }
    @Published public var accentPalette: KinoAccentPalette {
        didSet {
            userDefaults.set(accentPalette.rawValue, forKey: DefaultsKey.accentPalette)
        }
    }
    @Published public var dockTabs: [AppTab] {
        didSet {
            let raw = dockTabs.map(\.rawValue)
            userDefaults.set(raw, forKey: DefaultsKey.dockTabs)
        }
    }
    @Published public var startupTab: AppTab {
        didSet {
            userDefaults.set(startupTab.rawValue, forKey: DefaultsKey.startupTab)
        }
    }
    @Published public var isCinemaAggregatedMode: Bool {
        didSet {
            userDefaults.set(isCinemaAggregatedMode, forKey: DefaultsKey.cinemaAggregatedMode)
        }
    }
    @Published public var tmdbToken: String {
        didSet {
            persistCredential(
                tmdbToken,
                keychainKey: .tmdbReadToken,
                defaultsKey: DefaultsKey.tmdbToken
            )
        }
    }
    @Published public var omdbApiKey: String {
        didSet {
            persistCredential(
                omdbApiKey,
                keychainKey: .omdbApiKey,
                defaultsKey: DefaultsKey.omdbApiKey
            )
        }
    }
    @Published public var mdblistApiKey: String {
        didSet {
            persistCredential(
                mdblistApiKey,
                keychainKey: .mdblistApiKey,
                defaultsKey: DefaultsKey.mdblistApiKey
            )
        }
    }
    @Published public var tmdbCustomBaseURL: String {
        didSet {
            persistCredential(
                tmdbCustomBaseURL,
                keychainKey: .tmdbCustomBaseURL,
                defaultsKey: DefaultsKey.tmdbCustomBaseURL
            )
        }
    }
    @Published public var tmdbCustomImageBaseURL: String {
        didSet {
            persistCredential(
                tmdbCustomImageBaseURL,
                keychainKey: .tmdbCustomImageBaseURL,
                defaultsKey: DefaultsKey.tmdbCustomImageBaseURL
            )
        }
    }
    @Published public var discoverLayout: DiscoverLayoutConfig {
        didSet {
            if let data = try? JSONEncoder().encode(discoverLayout) {
                userDefaults.set(data, forKey: DefaultsKey.discoverLayout)
            }
        }
    }
    @Published public var appMode: AppMode {
        didSet {
            userDefaults.set(appMode.rawValue, forKey: DefaultsKey.appMode)
        }
    }
    @Published public var telemetry: DeviceTelemetry

    public let keychain: KeychainStore
    public let store: LocalStore
    public let tvboxClient: TVBoxClient
    public var cloudDriveService: CloudDriveService { tvboxClient.cloudDriveService }
    public let iCloudSyncService: ICloudSyncService
    public let iptvService: IPTVService
    public let angelLiveManager: AngelLiveManager
    public let liveDanmuService: LiveDanmuService
    public let bilibiliClient: BilibiliClient
    public let searchAggregator: SearchAggregator
    public let vodSourceAggregator: VodSourceAggregator
    public let discoverService: DiscoverCatalogService
    public let musicCoordinator: MusicPlayerCoordinator
    private let userDefaults: UserDefaults
    private let cloudConfigBox: CloudDriveConfigBox
    private var cancellables: Set<AnyCancellable> = []
    private var musicResumeDismissTask: Task<Void, Never>?

    private final class CloudDriveConfigBox: @unchecked Sendable {
        private let lock = NSLock()
        private var current: CloudDriveMountConfig

        init(_ initial: CloudDriveMountConfig) {
            self.current = initial
        }

        func read() -> CloudDriveMountConfig {
            lock.lock()
            defer { lock.unlock() }
            return current
        }

        func write(_ value: CloudDriveMountConfig) {
            lock.lock()
            defer { lock.unlock() }
            current = value
        }
    }

    private enum DefaultsKey {
        static let hapticsEnabled = "lgerkino.pref.hapticsEnabled"
        static let holdSpeed = "lgerkino.pref.holdSpeed"
        static let autoEnterPiP = "lgerkino.pref.autoEnterPiP"
        static let rememberSpeed = "lgerkino.pref.rememberSpeed"
        static let autoPlayNext = "lgerkino.pref.autoPlayNext"
        static let proMotion120Hz = "lgerkino.pref.proMotion120Hz"
        static let smartFrameInterpolation60FPS = "lgerkino.pref.smartFrameInterpolation60FPS"
        static let nativeQualityEnhancement = "lgerkino.pref.nativeQualityEnhancement"
        static let sdrToHDR = "lgerkino.pref.sdrToHDR"
        static let hdrStrength = "lgerkino.pref.hdrStrength"
        static let glassTheme = "lgerkino.pref.glassTheme"
        static let accentPalette = "lgerkino.pref.accentPalette"
        static let dockTabs = "lgerkino.pref.dockTabs"
        static let startupTab = "lgerkino.pref.startupTab"
        static let cinemaAggregatedMode = "lgerkino.pref.cinemaAggregatedMode"
        static let discoverLayout = "lgerkino.pref.discoverLayout"
        static let tmdbToken = "lgerkino.discover.tmdb.token.mirror"
        static let omdbApiKey = "lgerkino.discover.omdb.key.mirror"
        static let mdblistApiKey = "lgerkino.discover.mdblist.key.mirror"
        static let tmdbCustomBaseURL = "lgerkino.discover.tmdb.baseurl.mirror"
        static let tmdbCustomImageBaseURL = "lgerkino.discover.tmdb.imagebaseurl.mirror"
        static let appMode = "lgerkino.pref.appMode"
    }

    static func savedTheme(_ userDefaults: UserDefaults) -> KinoGlassTheme {
        (userDefaults.string(forKey: DefaultsKey.glassTheme)).flatMap(KinoGlassTheme.init(rawValue:)) ?? .daylight
    }

    public init(
        userDefaults: UserDefaults = .standard,
        keychain: KeychainStore = KeychainStore(),
        store: LocalStore? = nil,
        musicCoordinator: MusicPlayerCoordinator? = nil,
        tvboxClient: TVBoxClient? = nil
    ) {
        self.userDefaults = userDefaults
        self.keychain = keychain
        let resolvedStore = store ?? LocalStore()
        self.store = resolvedStore
        let configBox = CloudDriveConfigBox(resolvedStore.cloudDriveConfig)
        self.cloudConfigBox = configBox
        let resolvedTVBox = tvboxClient ?? TVBoxClient(
            cloudDriveConfigProvider: { configBox.read() }
        )
        self.tvboxClient = resolvedTVBox
        self.iCloudSyncService = ICloudSyncService(keychain: keychain)
        self.iptvService = IPTVService(store: resolvedStore)
        let angelMgr = AngelLiveManager(store: resolvedStore, keychain: keychain)
        self.angelLiveManager = angelMgr
        self.liveDanmuService = LiveDanmuService(angelLive: angelMgr)
        let biliClient = BilibiliClient(keychain: keychain, angelLiveManager: angelMgr)
        self.bilibiliClient = biliClient
        let aggregator = SearchAggregator(
            store: resolvedStore,
            tvboxClient: resolvedTVBox,
            angelLiveManager: angelMgr,
            bilibiliClient: biliClient,
            userDefaults: userDefaults
        )
        self.searchAggregator = aggregator
        self.vodSourceAggregator = VodSourceAggregator(tvboxClient: resolvedTVBox)
        self.discoverService = DiscoverCatalogService()
        self.musicCoordinator = musicCoordinator ?? MusicPlayerCoordinator(keychain: keychain)

        let storedHaptics = userDefaults.object(forKey: DefaultsKey.hapticsEnabled) as? Bool ?? true
        let storedHoldSpeed = userDefaults.object(forKey: DefaultsKey.holdSpeed) as? Double ?? 2.0
        let storedAutoPiP = userDefaults.object(forKey: DefaultsKey.autoEnterPiP) as? Bool ?? true
        let storedRememberSpeed = userDefaults.object(forKey: DefaultsKey.rememberSpeed) as? Bool ?? true
        let storedAutoPlayNext = userDefaults.object(forKey: DefaultsKey.autoPlayNext) as? Bool ?? true
        let storedProMotion120Hz = userDefaults.object(forKey: DefaultsKey.proMotion120Hz) as? Bool ?? true
        let storedSmooth60 = userDefaults.object(forKey: DefaultsKey.smartFrameInterpolation60FPS) as? Bool ?? false
        let storedNativeQuality = userDefaults.object(forKey: DefaultsKey.nativeQualityEnhancement) as? Bool ?? false
        let storedSDRToHDR = userDefaults.object(forKey: DefaultsKey.sdrToHDR) as? Bool ?? false
        let storedHDRStrength = (userDefaults.string(forKey: DefaultsKey.hdrStrength)).flatMap(VideoHDRStrength.init(rawValue:)) ?? .medium
        let storedGlassTheme = Self.savedTheme(userDefaults)
        let storedAccentPalette = (userDefaults.string(forKey: DefaultsKey.accentPalette)).flatMap(KinoAccentPalette.init(rawValue:)) ?? .default
        let storedDockRaw = userDefaults.stringArray(forKey: DefaultsKey.dockTabs) ?? []
        let parsedDock = storedDockRaw.compactMap(AppTab.init(rawValue:))
        let resolvedDock = Self.normalizedDockTabs(parsedDock)
        let rawStartupTab = (userDefaults.string(forKey: DefaultsKey.startupTab)).flatMap(AppTab.init(rawValue:)) ?? .watchNow
        let storedStartupTab: AppTab = rawStartupTab == .music ? .watchNow : rawStartupTab
        let storedAggregated = userDefaults.object(forKey: DefaultsKey.cinemaAggregatedMode) as? Bool ?? true
        let storedTMDBToken = Self.restoredSetting(
            keychain: keychain,
            userDefaults: userDefaults,
            keychainKey: .tmdbReadToken,
            defaultsKey: DefaultsKey.tmdbToken
        )
        let storedOMDbKey = Self.restoredSetting(
            keychain: keychain,
            userDefaults: userDefaults,
            keychainKey: .omdbApiKey,
            defaultsKey: DefaultsKey.omdbApiKey
        )
        let storedMDbListKey = Self.restoredSetting(
            keychain: keychain,
            userDefaults: userDefaults,
            keychainKey: .mdblistApiKey,
            defaultsKey: DefaultsKey.mdblistApiKey
        )
        let storedTMDBBase = Self.restoredSetting(
            keychain: keychain,
            userDefaults: userDefaults,
            keychainKey: .tmdbCustomBaseURL,
            defaultsKey: DefaultsKey.tmdbCustomBaseURL
        )
        let storedTMDBImageBase = Self.restoredSetting(
            keychain: keychain,
            userDefaults: userDefaults,
            keychainKey: .tmdbCustomImageBaseURL,
            defaultsKey: DefaultsKey.tmdbCustomImageBaseURL
        )
        let storedDiscoverLayout: DiscoverLayoutConfig = {
            if let data = userDefaults.data(forKey: DefaultsKey.discoverLayout),
               let decoded = try? JSONDecoder().decode(DiscoverLayoutConfig.self, from: data) {
                return decoded
            }
            return .default
        }()
        let storedAppMode = (userDefaults.string(forKey: DefaultsKey.appMode)).flatMap(AppMode.init(rawValue:)) ?? .cinema

        self.hapticsEnabled = storedHaptics
        self.preferredHoldSpeed = storedHoldSpeed
        self.autoEnterPiP = storedAutoPiP
        self.rememberSpeedAcrossEpisodes = storedRememberSpeed
        self.autoPlayNextEpisode = storedAutoPlayNext
        self.proMotion120HzEnabled = storedProMotion120Hz
        self.smartFrameInterpolation60FPS = storedSmooth60
        self.nativeQualityEnhancement = storedNativeQuality
        self.sdrToHDREnabled = storedSDRToHDR
        self.hdrEnhancementStrength = storedHDRStrength
        self.glassTheme = storedGlassTheme
        self.accentPalette = storedAccentPalette
        self.dockTabs = resolvedDock
        self.startupTab = storedStartupTab
        self.tabSelection = TabSelection(storedStartupTab)
        self.isCinemaAggregatedMode = storedAggregated
        self.tmdbToken = storedTMDBToken
        self.omdbApiKey = storedOMDbKey
        self.mdblistApiKey = storedMDbListKey
        self.tmdbCustomBaseURL = storedTMDBBase
        self.tmdbCustomImageBaseURL = storedTMDBImageBase
        self.discoverLayout = storedDiscoverLayout
        self.appMode = storedAppMode
        self.telemetry = DeviceTelemetry.current()
        self.activeSite = resolvedStore.preferredActiveSite()

        KinoHaptics.shared.isEnabled = storedHaptics
        KinoHaptics.shared.prepare()
        ProMotionDisplayPacer.shared.setEnabled(storedProMotion120Hz)

        // Forward LocalStore updates cleanly (BilibiliClient & SearchAggregator are observed directly by their own views
        // to avoid broadcasting unrelated high-frequency UI redraws across all 5 persistent tabs).
        resolvedStore.$document
            .dropFirst() // Initial cloud configuration and site were resolved above.
            .sink { [weak self] doc in
                guard let self else { return }
                self.cloudConfigBox.write(doc.cloudDriveConfig ?? CloudDriveMountConfig())
                self.storeRevision &+= 1
            }
            .store(in: &cancellables)
        resolvedStore.sitesDidChange
            .sink { [weak self] in self?.reconcileActiveSite() }
            .store(in: &cancellables)

        // DiscoverView loads its catalog on demand. Avoid competing with the
        // first scroll on other tabs for network, decoding and main-actor time.
        // Optional background iCloud sync on launch (deferred so first-frame scrolling stays 120Hz smooth).
        if resolvedStore.iCloudSyncConfig.autoSyncOnLaunch {
            let canAutoSync = self.iCloudSyncService.activeMode == .nativeCloudKit
                || resolvedStore.iCloudSyncConfig.hasBoundDriveFile
            if canAutoSync {
                Task(priority: .utility) { [weak self] in
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard let self else { return }
                    _ = try? await self.iCloudSyncService.sync(store: self.store, direction: .bidirectionalMerge)
                }
            }
        }

        // Defer CatPawOpen NodeMobile pre-warm well past cold launch so V8 startup never spikes CPU/thermal
        // state during initial scrolling (a major cause of intermittent cross-tab ProMotion drops).
        if EmbeddedCatPawRuntime.isFrameworkPresent {
            let enabledCatPawSubs = resolvedStore.subscriptions.filter {
                $0.enabled && CatPawBundleHelper.isCatPawSubscriptionURL($0.url)
            }
            let pendingCatPawSubs = enabledCatPawSubs.filter { sub in
                let cached = resolvedStore.document.cachedSites[sub.id] ?? []
                return !cached.contains(where: { $0.apiType == 14 })
            }
            if !pendingCatPawSubs.isEmpty {
                Task(priority: .background) { [weak self] in
                    try? await Task.sleep(nanoseconds: 4_500_000_000)
                    guard let self else { return }
                    for sub in pendingCatPawSubs {
                        _ = try? await self.refreshSubscription(sub)
                    }
                }
            } else if let primaryReady = enabledCatPawSubs.first,
                      let bundleURL = URL(string: primaryReady.url.trimmingCharacters(in: .whitespacesAndNewlines)) {
                Task.detached(priority: .background) {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    await EmbeddedCatPawRuntime.shared.prewarm(bundleURL: bundleURL)
                }
            }
        }
    }

    public func selectTab(_ tab: AppTab) {
        if tab == .music {
            enterMusicMode()
            return
        }
        guard selectedTab != tab else { return }
        KinoHaptics.shared.selection()
        if detailPushDepth != 0 { detailPushDepth = 0 }
        selectedTab = tab
    }

    /// Switches to Search tab and immediately searches VOD sites (used by CatPaw `msearch:` cards like Douban home).
    public func triggerVodSearch(keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        KinoHaptics.shared.selection()
        if detailPushDepth != 0 { detailPushDepth = 0 }
        selectedTab = .search
        searchAggregator.search(keyword: trimmed, scope: .vod)
    }

    public func setTabNavigationDepth(_ depth: Int, for tab: AppTab) {
        let clamped = max(0, depth)
        if (tabDetailDepths[tab] ?? 0) != clamped {
            tabDetailDepths[tab] = clamped
        }
        if tab == selectedTab && clamped == 0 && detailPushDepth != 0 {
            detailPushDepth = 0
        }
    }

    public func reconcileTabBarVisibilityAfterPlayerDismiss() {
        if (tabDetailDepths[selectedTab] ?? 0) == 0 && detailPushDepth != 0 {
            detailPushDepth = 0
        }
    }

    public func pushDetailView() {
        detailPushDepth += 1
    }

    public func popDetailView() {
        detailPushDepth = max(0, detailPushDepth - 1)
    }

    public func selectSite(_ site: SiteConfig) {
        KinoHaptics.shared.selection()
        if let sub = store.subscriptions.first(where: { $0.id == site.subscriptionId }), !sub.enabled {
            var enabledSub = sub
            enabledSub.enabled = true
            store.upsertSubscription(enabledSub)
        }
        isCinemaAggregatedMode = false
        activeSite = site
        store.selectActiveSite(site.id)
    }

    public func selectAggregatedCinemaMode() {
        KinoHaptics.shared.selection()
        isCinemaAggregatedMode = true
    }

    public func toggleGlassTheme() {
        KinoHaptics.shared.selection()
        switch glassTheme {
        case .daylight: glassTheme = .obsidian
        case .obsidian: glassTheme = .translucent
        case .translucent: glassTheme = .daylight
        }
    }

    public func replaceDockSlot(at index: Int, with tab: AppTab) {
        guard tab != .music, dockTabs.indices.contains(index) else { return }
        var updated = dockTabs
        if let existingIdx = updated.firstIndex(of: tab) {
            updated.swapAt(existingIdx, index)
        } else {
            updated[index] = tab
        }
        dockTabs = updated
        KinoHaptics.shared.selection()
    }

    public func resetDockTabs() {
        dockTabs = AppTab.defaultDockTabs
        KinoHaptics.shared.selection()
    }

    public func setStartupTab(_ tab: AppTab) {
        guard tab != .music, startupTab != tab else { return }
        startupTab = tab
        KinoHaptics.shared.selection()
    }

    private static func normalizedDockTabs(_ candidates: [AppTab]) -> [AppTab] {
        var unique: [AppTab] = []
        for tab in candidates where tab != .music && !unique.contains(tab) {
            unique.append(tab)
        }
        // Migrate legacy 5-tab or music-containing stored layouts cleanly to the 4-tab Cinema default.
        guard unique.count == 4 else {
            return AppTab.defaultDockTabs
        }
        return unique
    }

    /// Switches the active Cinema view to a specific subscription by enabling it (if needed)
    /// and selecting its best reachable non-utility site.
    @discardableResult
    public func selectSubscription(_ subscriptionId: String) -> SiteConfig? {
        if let sub = store.subscriptions.first(where: { $0.id == subscriptionId }), !sub.enabled {
            var enabledSub = sub
            enabledSub.enabled = true
            store.upsertSubscription(enabledSub)
        }
        let subSites = store.mergedSites(includeHidden: false).filter { $0.subscriptionId == subscriptionId }
        guard !subSites.isEmpty else { return nil }
        let reachable = subSites.filter { LocalStore.isSiteLikelyReachable($0) }
        let target = reachable.first(where: { !$0.isUtilityStub })
            ?? reachable.first
            ?? subSites.first(where: { !$0.isUtilityStub })
            ?? subSites.first
        if let target {
            selectSite(target)
        }
        return target
    }

    public func enterMusicMode() {
        KinoHaptics.shared.selection()
        if activePlaybackRequest != nil {
            activePlaybackRequest = nil
        }
        dismissMusicResumePrompt()
        detailPushDepth = 0
        appMode = .music
    }

    public func enterCinemaMode() {
        KinoHaptics.shared.selection()
        musicCoordinator.pauseForCinemaMode()
        dismissMusicResumePrompt()
        if selectedTab == .music {
            selectedTab = startupTab == .music ? .discover : startupTab
        }
        appMode = .cinema
    }

    public func presentPlayer(request: PlaybackMediaRequest) {
        KinoHaptics.shared.tap()
        dismissMusicResumePrompt()
        musicCoordinator.fadeOutAndPauseForVideo()
        activePlaybackRequest = request
    }

    public func dismissMusicResumePrompt() {
        musicResumeDismissTask?.cancel()
        musicResumeDismissTask = nil
        musicResumePromptTrack = nil
        musicCoordinator.dismissVideoResumePrompt()
    }

    public func resumeMusicAfterVideo() {
        musicResumeDismissTask?.cancel()
        musicResumeDismissTask = nil
        musicResumePromptTrack = nil
        musicCoordinator.resumeAfterVideo()
    }

    public var monthlyListeningSeconds: TimeInterval {
        musicCoordinator.monthlyListeningSeconds
    }

    public var monthlyListeningHours: Double {
        musicCoordinator.monthlyListeningHours
    }

    private func handleVideoPlayerDismissed() {
        reconcileTabBarVisibilityAfterPlayerDismiss()
        // Always restore `.playback` AVAudioSession & Lock Screen NowPlaying metadata after video exits.
        musicCoordinator.restoreAudioSessionAfterVideo()
        guard let pausedTrack = musicCoordinator.recentlyPausedTrackForVideo else { return }
        guard !musicCoordinator.isPlaying else {
            musicCoordinator.dismissVideoResumePrompt()
            return
        }
        musicResumeDismissTask?.cancel()
        musicResumePromptTrack = pausedTrack
        musicResumeDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.musicResumePromptTrack = nil
            self.musicCoordinator.dismissVideoResumePrompt()
        }
    }

    /// Invoked when app transitions to `.background` to minimize memory footprint, thermal draw, and idle JS/socket wakeups.
    public func handleBackgroundTransition() {
        KinoImageCache.shared.purgeMemoryOnly()
        #if canImport(UIKit)
        FluidArtworkBlurCache.shared.purgeMemory()
        #endif
        let hasActivePlayback = activePlaybackRequest != nil
        angelLiveManager.releaseIdleRuntimes(olderThan: hasActivePlayback ? 45 : 0)
        if !hasActivePlayback {
            liveDanmuService.disconnect()
            CloudStreamAcceleratorServer.shared.purgeAllCaches()
            BiliLocalMediaServer.shared.clearSegmentCache()
        }
        Self.pruneTemporaryDashManifests(olderThan: 3600)
    }

    /// Explicit user-triggered cache & memory hygiene action from Library telemetry console.
    public func performFullMemoryAndCacheCleanup() {
        KinoImageCache.shared.clearCache()
        vodSourceAggregator.clearCache()
        CloudStreamAcceleratorServer.shared.purgeAllCaches()
        BiliLocalMediaServer.shared.clearSegmentCache()
        angelLiveManager.releaseIdleRuntimes(olderThan: 0)
        Self.pruneTemporaryDashManifests(olderThan: 0)
        URLCache.shared.removeAllCachedResponses()
    }

    @discardableResult
    public static func pruneTemporaryDashManifests(olderThan maxAgeSeconds: TimeInterval) -> Int {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-bili-dash", isDirectory: true)
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        let cutoff = Date().addingTimeInterval(-max(0, maxAgeSeconds))
        var removed = 0
        for file in files {
            if maxAgeSeconds <= 0 {
                if (try? fm.removeItem(at: file)) != nil { removed += 1 }
            } else {
                let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if modified < cutoff, (try? fm.removeItem(at: file)) != nil {
                    removed += 1
                }
            }
        }
        return removed
    }

    /// Refreshes a subscription via `TVBoxClient` and persists discovered sites & TVBox live sources.
    @discardableResult
    public func refreshSubscription(_ sub: SubscriptionItem) async throws -> SubscriptionRefreshResult {
        if sub.url.lowercased().hasPrefix("local://") {
            let existing = store.document.cachedSites[sub.id] ?? []
            return SubscriptionRefreshResult(sites: existing, liveSources: [])
        }
        do {
            let result = try await tvboxClient.refreshSubscription(sub)
            try Task.checkCancellation()
            guard store.document.subscriptions.first(where: { $0.id == sub.id }) == sub else { throw CancellationError() }
            if !result.multiRepoEntries.isEmpty && result.sites.isEmpty {
                // Multi-repo index detected; caller UI will let the user pick a sub-repo line
                return result
            }
            var updatedSub = sub
            if let rt = result.resolvedRuntimeUrl, !rt.isEmpty {
                updatedSub.runtimeUrl = rt
            }
            updatedSub.siteCount = result.sites.count
            updatedSub.lastUpdatedAt = Date().timeIntervalSince1970 * 1000
            updatedSub.lastError = result.warning
            store.upsertSubscription(updatedSub)
            store.setCachedSites(
                for: updatedSub.id,
                sites: result.sites,
                tvBoxLiveSources: result.liveSources
            )
            return result
        } catch {
            if !(error is CancellationError), store.document.subscriptions.first(where: { $0.id == sub.id }) == sub {
                store.recordSubscriptionError(id: sub.id, error: error.localizedDescription)
            }
            throw error
        }
    }

    private func persistCredential(
        _ rawValue: String,
        keychainKey: KeychainKey,
        defaultsKey: String
    ) {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        try? keychain.setString(value, for: keychainKey.rawValue)
        userDefaults.set(value, forKey: defaultsKey)
    }

    private static func restoredSetting(
        keychain: KeychainStore,
        userDefaults: UserDefaults,
        keychainKey: KeychainKey,
        defaultsKey: String
    ) -> String {
        if let secure = try? keychain.string(for: keychainKey.rawValue),
           !secure.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return secure
        }
        let mirrored = userDefaults.string(forKey: defaultsKey) ?? ""
        if !mirrored.isEmpty {
            try? keychain.setString(mirrored, for: keychainKey.rawValue)
        }
        return mirrored
    }

    private func reconcileActiveSite() {
        let visible = store.mergedSites(includeHidden: false)
        if let current = activeSite, let updated = visible.first(where: { $0.id == current.id }) {
            if activeSite != updated { activeSite = updated }
        } else {
            let fallback = store.preferredActiveSite(in: visible)
            if activeSite != fallback { activeSite = fallback }
        }
    }
}
