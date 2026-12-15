import XCTest
@testable import Lgerkino

final class Phase6BugfixTests: XCTestCase {
    // MARK: - CatVod half-typed LAN address

    func testMalformedIPv4HostsAreTreatedAsInvalid() {
        XCTAssertTrue(LocalStore.isLoopbackAddress("http://192.168.1."))
        XCTAssertTrue(LocalStore.isLoopbackAddress("192.168.1"))
        XCTAssertTrue(LocalStore.isLoopbackAddress("http://192.168.1.300:19988"))
        XCTAssertTrue(LocalStore.isLoopbackAddress("http://127.0.0.1:19988"))
        XCTAssertFalse(LocalStore.isLoopbackAddress("http://192.168.1.6:19988"))
        XCTAssertFalse(LocalStore.isLoopbackAddress("https://catvod.example.com"))
    }

    // MARK: - Bilibili Search History & Hero Scroll Isolation

    @MainActor
    func testBilibiliSearchHistoryAddDeduplicateCapAndMerge() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-bili-hist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LocalStore(storageDirectory: tempDir)
        for idx in 1...24 {
            store.addBilibiliSearchHistory("关键词\(idx)")
        }
        XCTAssertEqual(store.bilibiliSearchHistory.count, 20)
        XCTAssertEqual(store.bilibiliSearchHistory.first, "关键词24")

        // Re-searching an older term promotes it to the top without duplicating.
        store.addBilibiliSearchHistory("关键词10")
        XCTAssertEqual(store.bilibiliSearchHistory.first, "关键词10")
        XCTAssertEqual(store.bilibiliSearchHistory.count, 20)

        store.removeBilibiliSearchHistory("关键词10")
        XCTAssertNotEqual(store.bilibiliSearchHistory.first, "关键词10")

        let incoming = CinemaStoreDocument(bilibiliSearchHistory: ["鬼灭之刃", "关键词24"])
        let merged = CinemaBackupCodec.merge(local: store.document, incoming: incoming)
        XCTAssertTrue(merged.bilibiliSearchHistory?.contains("鬼灭之刃") ?? false)
        XCTAssertLessThanOrEqual(merged.bilibiliSearchHistory?.count ?? 0, 20)
    }

    @MainActor
    func testHeroScrollModelAnchorStaysStableWithoutFeedback() {
        let box = KinoHeroScrollBox()
        box.model.updateFromScroll(rawOffset: 54, stageHeight: 540)
        XCTAssertEqual(box.model.delta, 0, accuracy: 0.01)

        box.model.updateFromScroll(rawOffset: -146, stageHeight: 540)
        XCTAssertEqual(box.model.delta, -200, accuracy: 0.01)

        // Extreme scroll far below hero clamps cleanly so updates cease.
        box.model.updateFromScroll(rawOffset: -2000, stageHeight: 540)
        let clamped = box.model.delta
        box.model.updateFromScroll(rawOffset: -3000, stageHeight: 540)
        XCTAssertEqual(box.model.delta, clamped, accuracy: 0.01)
    }

    // MARK: - Danmu scheduler overtaking

    func testFastBulletCannotOvertakeSlowBulletInSameLane() {
        let scheduler = DanmuTrackScheduler(minHorizontalGap: 30)
        // Slow bullet still has its tail 300px inside the screen; a much faster newcomer would catch it.
        let slots = [DanmuTrackSlot(trailingRightEdge: 300, speedPxPerSec: 60)]
        XCTAssertNil(scheduler.findAvailableScrollLane(slots: slots, canvasWidth: 800, newBulletWidth: 120, newSpeedPxPerSec: 260))
        // A newcomer with the same speed never closes the gap.
        XCTAssertEqual(scheduler.findAvailableScrollLane(slots: slots, canvasWidth: 800, newBulletWidth: 120, newSpeedPxPerSec: 60), 0)
    }

    // MARK: - Cloud-drive / CatVod / CatPawOpen / T4 Play URL Normalization

    private func makeCatVodSite(baseUrl: String = "http://192.168.1.100:19988") -> SiteConfig {
        SiteConfig(
            id: "sub-cat::huban",
            subscriptionId: "sub-cat",
            subscriptionName: "NAS CatVod",
            subscriptionType: .catvod,
            key: "huban",
            name: "虎斑|4K",
            api: "/spider/huban/3",
            searchable: true,
            filterable: true,
            quickSearch: true,
            ext: nil,
            hidden: false,
            order: 0,
            baseUrl: baseUrl,
            apiType: 3
        )
    }

    func testPlayableURLHandlesUnescapedBracketsAndChineseCharacters() {
        let raw = "https://dl-pc.quark.cn/file/[4.3GB]两京十五日 01.mkv?name=两京十五日&encoded=%E4%B8%A4"
        let url = TVBoxClient.playableURL(from: raw)
        XCTAssertNotNil(url)
        XCTAssertTrue(url?.absoluteString.contains("%5B4.3GB%5D") == true)
        XCTAssertTrue(url?.absoluteString.contains("%E4%B8%A4") == true)
        XCTAssertFalse(url?.absoluteString.contains("%25E4") == true)
    }

    func testParsePlayURLRewritesLoopbackAndRelativeProxyURLs() {
        let site = makeCatVodSite(baseUrl: "http://192.168.1.100:19988")

        // 1. Remote CatVod loopback proxy rewritten to LAN IP
        let loopbackRes = TVBoxClient.parsePlayURLResponse(
            json: [
                "url": ["原画", "http://127.0.0.1:19988/proxy/quark/[4.3GB]两京十五日.mkv"],
                "header": ["User-Agent": "Quark", "Cookie": "k=v", "X-Num": 42]
            ],
            fallbackURL: "token123",
            site: site
        )
        XCTAssertTrue(loopbackRes.url.hasPrefix("http://192.168.1.100:19988/proxy/quark/"))
        XCTAssertNotNil(TVBoxClient.playableURL(from: loopbackRes.url, site: site))
        XCTAssertEqual(loopbackRes.headers?["Cookie"], "k=v")
        XCTAssertEqual(loopbackRes.headers?["X-Num"], "42")

        // 2. On-device CatPawOpen (`apiType == 14`) preserves local 127.0.0.1 worker URL
        var embeddedSite = site
        embeddedSite.apiType = 14
        embeddedSite.baseUrl = "https://example.com/index.js.md5"
        let embeddedRes = TVBoxClient.parsePlayURLResponse(
            json: ["url": ["原画", "http://127.0.0.1:45678/proxy/quark/[4.3GB]01.mkv"]],
            fallbackURL: "token123",
            site: embeddedSite
        )
        XCTAssertTrue(embeddedRes.url.hasPrefix("http://127.0.0.1:45678/proxy/quark/"))

        // 3. Relative `/proxy/...` path for remote CatVod
        let relativeRes = TVBoxClient.parsePlayURLResponse(
            json: ["url": ["夸克原画", "/proxy/quark/stream?id=1"]],
            fallbackURL: "token123",
            site: site
        )
        XCTAssertEqual(relativeRes.url, "http://192.168.1.100:19988/proxy/quark/stream?id=1")

        // 4. `proxy://...` URI
        let proxySchemeRes = TVBoxClient.parsePlayURLResponse(
            json: ["url": "proxy://do=quark&id=abc"],
            fallbackURL: "token123",
            site: site
        )
        XCTAssertEqual(proxySchemeRes.url, "http://192.168.1.100:19988/proxy?do=quark&id=abc")

        // 5. Nested `data` wrapper + `label$url` format
        let nestedRes = TVBoxClient.parsePlayURLResponse(
            json: ["code": 0, "data": ["url": "原画$https://cdn.example.com/v.m3u8#超清$https://cdn.example.com/v2.m3u8"]],
            fallbackURL: "token123",
            site: site
        )
        XCTAssertEqual(nestedRes.url, "https://cdn.example.com/v.m3u8")

        // 6. Array of objects `[{"name": ..., "url": ...}]`
        let objectArrayRes = TVBoxClient.parsePlayURLResponse(
            json: ["url": [["name": "原画", "url": "https://cdn.example.com/4k.mp4"]]],
            fallbackURL: "token123",
            site: site
        )
        XCTAssertEqual(objectArrayRes.url, "https://cdn.example.com/4k.mp4")
    }

    @MainActor
    func testSelectSubscriptionEnablesAndActivatesSite() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lgerkino-subswitch-\(UUID().uuidString)", isDirectory: true)
        let store = LocalStore(storageDirectory: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let sub1 = SubscriptionItem(id: "sub-1", name: "配置A", url: "https://a.example/tv.json", type: .tvbox, enabled: true)
        let sub2 = SubscriptionItem(id: "sub-2", name: "配置B", url: "https://b.example/tv.json", type: .tvbox, enabled: false)
        store.upsertSubscription(sub1)
        store.upsertSubscription(sub2)

        let siteA = SiteConfig(
            id: "sub-1::huban",
            subscriptionId: "sub-1",
            subscriptionName: "配置A",
            subscriptionType: .tvbox,
            key: "huban",
            name: "虎斑|4K",
            api: "https://a.example/huban",
            searchable: true,
            filterable: true,
            quickSearch: true,
            ext: nil,
            hidden: false,
            order: 0,
            baseUrl: nil,
            apiType: 4
        )
        let siteB = SiteConfig(
            id: "sub-2::wogg",
            subscriptionId: "sub-2",
            subscriptionName: "配置B",
            subscriptionType: .tvbox,
            key: "wogg",
            name: "玩偶4K",
            api: "https://b.example/wogg",
            searchable: true,
            filterable: true,
            quickSearch: true,
            ext: nil,
            hidden: false,
            order: 0,
            baseUrl: nil,
            apiType: 4
        )
        store.setCachedSites(for: "sub-1", sites: [siteA])
        store.setCachedSites(for: "sub-2", sites: [siteB])

        let container = AppContainer(store: store)
        XCTAssertEqual(container.activeSite?.id, "sub-1::huban")

        let switched = container.selectSubscription("sub-2")
        XCTAssertEqual(switched?.id, "sub-2::wogg")
        XCTAssertEqual(container.activeSite?.id, "sub-2::wogg")
        XCTAssertTrue(store.subscriptions.first(where: { $0.id == "sub-2" })?.enabled == true)
    }

    // MARK: - v1.6.2 Quark Original Quality & Pro Variable-Speed Playback

    func testCloudDriveMergeCookiePairsRefreshesPuusWithoutLosingPus() {
        let base = "__pus=abc123; __puus=old_token; kps=xyz"
        let merged = CloudDriveService.mergeCookiePairs(base: base, updates: ["__puus": "fresh_puus_999", "extra": "1"])
        XCTAssertTrue(merged.contains("__pus=abc123"))
        XCTAssertTrue(merged.contains("__puus=fresh_puus_999"))
        XCTAssertFalse(merged.contains("old_token"))
        XCTAssertTrue(merged.contains("kps=xyz"))
        XCTAssertTrue(merged.contains("extra=1"))
    }

    func testParsePlayURLPreservesRelativeProxyOriginalQualityBeforeTranscode() {
        let site = makeCatVodSite(baseUrl: "http://192.168.1.100:19988")
        let res = TVBoxClient.parsePlayURLResponse(
            json: [
                "url": ["原画", "/proxy/quark/raw?id=42", "超清", "https://v.quark.cn/transcode.m3u8"]
            ],
            fallbackURL: "token",
            site: site
        )
        XCTAssertEqual(res.url, "http://192.168.1.100:19988/proxy/quark/raw?id=42")
    }

    func testEnsureCloudDrivePlaybackHeadersAddsQuarkAndUCReferer() {
        let quarkHeaders = TVBoxClient.ensureCloudDrivePlaybackHeaders(
            for: "https://dl-pc-zb.quark.cn/download/movie.mkv",
            headers: ["Cookie": "__puus=abc"]
        )
        XCTAssertEqual(quarkHeaders["Referer"], "https://pan.quark.cn/")
        XCTAssertEqual(quarkHeaders["Cookie"], "__puus=abc")

        let ucHeaders = TVBoxClient.ensureCloudDrivePlaybackHeaders(
            for: "https://dl-pc.uc.cn/download/movie.mp4",
            headers: [:]
        )
        XCTAssertEqual(ucHeaders["Referer"], "https://drive.uc.cn/")

        let existingReferer = TVBoxClient.ensureCloudDrivePlaybackHeaders(
            for: "https://dl-pc-zb.quark.cn/download/movie.mkv",
            headers: ["referer": "https://custom.quark.cn/"]
        )
        XCTAssertNil(existingReferer["Referer"])
        XCTAssertEqual(existingReferer["referer"], "https://custom.quark.cn/")
    }

    func testPlaybackEngineRouterRoutesQuarkMKVCookieAndProxyToFFmpeg() {
        let quarkURL = URL(string: "https://dl-pc-zb.quark.cn/download/12345")!
        XCTAssertEqual(
            PlaybackEngineRouter.resolveEffectiveEngine(url: quarkURL, headers: [:], routeName: "夸克原画", preference: .auto),
            .ffmpeg
        )

        let mkvURL = URL(string: "https://cdn.example.com/movie.mkv")!
        XCTAssertEqual(
            PlaybackEngineRouter.resolveEffectiveEngine(url: mkvURL, headers: [:], preference: .auto),
            .ffmpeg
        )

        let localProxy = URL(string: "http://127.0.0.1:45678/proxy/quark/123")!
        XCTAssertEqual(
            PlaybackEngineRouter.resolveEffectiveEngine(url: localProxy, headers: [:], preference: .auto),
            .ffmpeg
        )

        let cookieMP4 = URL(string: "https://cdn.example.com/video.mp4")!
        XCTAssertEqual(
            PlaybackEngineRouter.resolveEffectiveEngine(url: cookieMP4, headers: ["Cookie": "a=1"], preference: .auto),
            .ffmpeg
        )

        let plainHLS = URL(string: "https://cdn.example.com/master.m3u8")!
        XCTAssertEqual(
            PlaybackEngineRouter.resolveEffectiveEngine(url: plainHLS, headers: [:], preference: .auto),
            .auto
        )
        // Explicit user override is always respected
        XCTAssertEqual(
            PlaybackEngineRouter.resolveEffectiveEngine(url: quarkURL, headers: [:], preference: .avPlayer),
            .avPlayer
        )

        let cookies = PlaybackEngineRouter.parseHTTPCookies(from: "__pus=1; __puus=2", for: quarkURL)
        XCTAssertEqual(cookies.count, 2)
        XCTAssertEqual(cookies.first?.domain, ".quark.cn")
    }

    func testThermalPolicyScalesBufferAndFrameQueueWithPlaybackRate() {
        let rate1x = PlaybackThermalPolicy.resolve(isLive: false, playbackRate: 1.0, thermalState: .nominal, isLowPowerMode: false)
        let rate2x = PlaybackThermalPolicy.resolve(isLive: false, playbackRate: 2.0, thermalState: .nominal, isLowPowerMode: false)
        let rate3x = PlaybackThermalPolicy.resolve(isLive: false, playbackRate: 3.0, thermalState: .nominal, isLowPowerMode: false)

        XCTAssertEqual(rate1x.preferredForwardBufferDuration, 15.0, accuracy: 0.01)
        XCTAssertGreaterThan(rate2x.preferredForwardBufferDuration, rate1x.preferredForwardBufferDuration)
        XCTAssertGreaterThanOrEqual(rate3x.preferredForwardBufferDuration, rate2x.preferredForwardBufferDuration)
        XCTAssertGreaterThan(rate2x.videoFrameQueueCapacity, rate1x.videoFrameQueueCapacity)

        let hot3x = PlaybackThermalPolicy.resolve(isLive: false, playbackRate: 3.0, thermalState: .serious, isLowPowerMode: false)
        XCTAssertLessThan(hot3x.preferredForwardBufferDuration, rate3x.preferredForwardBufferDuration)
        XCTAssertLessThan(hot3x.videoFrameQueueCapacity, rate2x.videoFrameQueueCapacity)
    }

    func testRateAwareVideoClockSyncExtrapolatesAtActiveSpeedWithoutFalseFlush() {
        var delayCount = 0
        // At 2.5x speed, 0.04s wall-clock elapsed advances media clock by 0.10s (10.0 -> 10.10).
        // A frame at 10.105s is within 0.5 frame duration (24fps -> ~0.02s), so it should render (.next).
        let (diff1, decision1) = PlaybackClockSyncEngine.evaluate(
            clockTimeSeconds: 10.0,
            elapsedSinceClockUpdate: 0.04,
            videoDelay: 0,
            nextVideoTime: 10.105,
            fps: 24.0,
            playbackRate: 2.5,
            frameCount: 12,
            delayCount: &delayCount
        )
        XCTAssertEqual(diff1, 0.005, accuracy: 0.001)
        XCTAssertEqual(decision1, .next)
        XCTAssertEqual(delayCount, 0)

        // A frame 0.15s behind at 2.5x is within the 0.20s high-speed tolerance (0.08 * 2.5 = 0.20),
        // so it should still present cleanly without dropping or flushing!
        let (_, decision2) = PlaybackClockSyncEngine.evaluate(
            clockTimeSeconds: 10.0,
            elapsedSinceClockUpdate: 0.0,
            videoDelay: 0,
            nextVideoTime: 9.85,
            fps: 24.0,
            playbackRate: 2.5,
            frameCount: 12,
            delayCount: &delayCount
        )
        XCTAssertEqual(decision2, .next)
    }
}
