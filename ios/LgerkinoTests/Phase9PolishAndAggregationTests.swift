import XCTest
@testable import Lgerkino

final class Phase9PolishAndAggregationTests: XCTestCase {
    // MARK: - Multi-Source 4K Aggregation & Title Normalization

    func testVodSourceAggregatorNormalizesAndMerges4KSources() {
        XCTAssertEqual(
            VodSourceAggregator.normalizeTitle("[4K] 巴拿马文件 (2025) 蓝光中字"),
            VodSourceAggregator.normalizeTitle("巴拿马文件")
        )
        XCTAssertEqual(
            VodSourceAggregator.normalizeTitle("【原画】庆余年 第二季 4K HDR"),
            VodSourceAggregator.normalizeTitle("庆余年第二季")
        )

        let itemA = VodItem(
            siteId: "sub::wanou",
            siteName: "玩偶|4K",
            vodId: "101",
            vodName: "巴拿马文件",
            vodPic: "https://example.com/a.jpg",
            vodRemarks: "4K",
            vodYear: "2025"
        )
        let itemB = VodItem(
            siteId: "sub::muou",
            siteName: "木偶|4K",
            vodId: "202",
            vodName: "[4K] 巴拿马文件 (2025)",
            vodPic: "https://example.com/b.jpg",
            vodRemarks: "原画",
            vodYear: "2025"
        )
        let itemC = VodItem(
            siteId: "sub::labi",
            siteName: "蜡笔|4K",
            vodId: "303",
            vodName: "另一部电影",
            vodPic: "https://example.com/c.jpg"
        )

        let merged = VodSourceAggregator.mergeItems([itemA, itemB, itemC])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].sourceCount, 2)
        XCTAssertEqual(merged[0].primary.siteId, "sub::wanou")
        XCTAssertEqual(merged[0].sources.map(\.siteId), ["sub::wanou", "sub::muou"])
        XCTAssertEqual(merged[1].sourceCount, 1)

        let score = VodSourceAggregator.matchScore(candidate: itemB, targetTitle: itemA.vodName, targetYear: itemA.vodYear)
        XCTAssertGreaterThanOrEqual(score, 100)
    }

    func testPrioritizedAggregationSitesPlaces4KFirstAndSkipsUtilityStubs() {
        let sites = [
            SiteConfig(id: "1", subscriptionId: "s", subscriptionName: "sub", subscriptionType: .tvbox, key: "push_agent", name: "推送", api: "https://a.com", order: 0),
            SiteConfig(id: "2", subscriptionId: "s", subscriptionName: "sub", subscriptionType: .tvbox, key: "normal", name: "普通站", api: "https://b.com", order: 1),
            SiteConfig(id: "3", subscriptionId: "s", subscriptionName: "sub", subscriptionType: .tvbox, key: "wanou", name: "玩偶|4K", api: "https://c.com", order: 5),
            SiteConfig(id: "4", subscriptionId: "s", subscriptionName: "sub", subscriptionType: .tvbox, key: "local_mount", name: "Alist", api: "https://d.com", order: 0, apiType: 10)
        ]

        let prioritized = VodSourceAggregator.prioritizedAggregationSites(from: sites, limit: 10)
        XCTAssertEqual(prioritized.map(\.id), ["3", "2"])
    }

    // MARK: - Cross-Platform Live Streamer Following Persistence & Sync

    @MainActor
    func testFollowedLiveStreamersPersistAndMergeWithTombstones() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lgerkino-follow-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LocalStore(storageDirectory: tempDir)
        let room = AngelLiveRoom(
            pluginKey: "src::huya",
            platform: "huya",
            platformName: "虎牙",
            roomId: "660000",
            userId: "u123",
            userName: "姿态",
            roomTitle: "LPL 解说",
            roomCover: "https://example.com/cover.jpg",
            userHeadImg: "https://example.com/avatar.jpg"
        )

        XCTAssertFalse(store.isLiveStreamerFollowed(platform: "huya", roomId: "660000"))
        XCTAssertTrue(store.toggleFollowLiveStreamer(room))
        XCTAssertTrue(store.isLiveStreamerFollowed(platform: "huya", roomId: "660000"))
        XCTAssertEqual(store.followedLiveStreamers.count, 1)

        // Reload from disk and verify persistence
        let reloaded = LocalStore(storageDirectory: tempDir)
        XCTAssertEqual(reloaded.followedLiveStreamers.count, 1)
        XCTAssertEqual(reloaded.followedLiveStreamers.first?.userName, "姿态")

        // Unfollow generates a tombstone so sync won't resurrect the unfollowed streamer
        let beforeUnfollowDoc = store.document
        XCTAssertFalse(store.toggleFollowLiveStreamer(room))
        XCTAssertEqual(store.followedLiveStreamers.count, 0)

        let merged = CinemaBackupCodec.merge(local: store.document, incoming: beforeUnfollowDoc)
        XCTAssertEqual(merged.followedLiveStreamers.count, 0)
    }

    // MARK: - Glass Theme & Aggregated Mode Persistence

    @MainActor
    func testAppContainerPersistsGlassThemeAndAggregatedMode() {
        let suiteName = "com.lgerkino.tests.phase9.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let container = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(container.glassTheme, .daylight)
        XCTAssertTrue(container.isCinemaAggregatedMode)

        container.toggleGlassTheme()
        XCTAssertEqual(container.glassTheme, .obsidian)
        container.isCinemaAggregatedMode = false

        let reloaded = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(reloaded.glassTheme, .obsidian)
        XCTAssertFalse(reloaded.isCinemaAggregatedMode)
    }

    // MARK: - v1.8.0 Quark Parallel Accelerator & Bilibili Engine Routing

    func testCloudStreamAcceleratorRangeParsingAndPrefetchPlanning() {
        let bounded = CloudByteRangeRequest.parse("bytes=1024-4095")
        XCTAssertEqual(bounded, CloudByteRangeRequest(start: 1024, end: 4095))

        let openEnded = CloudByteRangeRequest.parse("bytes=65536-")
        XCTAssertEqual(openEnded, CloudByteRangeRequest(start: 65536, end: nil))

        XCTAssertNil(CloudByteRangeRequest.parse("bytes=-500"))
        XCTAssertNil(CloudByteRangeRequest.parse("invalid"))

        XCTAssertEqual(
            CloudStreamAccelerationPolicy.parseTotalLength(fromContentRange: "bytes 0-1048575/524288000"),
            524_288_000
        )
        XCTAssertNil(CloudStreamAccelerationPolicy.parseTotalLength(fromContentRange: "bytes 0-1023/*"))

        let plan = CloudStreamAccelerationPolicy.planPrefetchChunkIndices(
            fromOffset: 1_536 * 1024,
            totalLength: 10 * 1_536 * 1024,
            chunkSize: 1_536 * 1024,
            windowCount: 6
        )
        XCTAssertEqual(plan, [1, 2, 3, 4, 5, 6])

        let tailPlan = CloudStreamAccelerationPolicy.planPrefetchChunkIndices(
            fromOffset: 8 * 1_536 * 1024,
            totalLength: 10 * 1_536 * 1024,
            chunkSize: 1_536 * 1024,
            windowCount: 6
        )
        XCTAssertEqual(tailPlan, [8, 9])
    }

    func testCloudStreamAccelerationPolicyTargetsQuarkDirectFilesOnly() {
        let quarkDirect = URL(string: "https://dl-pc-zb.pds.quark.cn/download/abc?filename=movie.mkv")!
        XCTAssertTrue(CloudStreamAccelerationPolicy.shouldAccelerate(url: quarkDirect, isLive: false))
        XCTAssertEqual(CloudStreamAccelerationPolicy.inferredExtension(from: quarkDirect), "mkv")

        let quarkHLS = URL(string: "https://v.quark.cn/transcode/index.m3u8")!
        XCTAssertFalse(CloudStreamAccelerationPolicy.shouldAccelerate(url: quarkHLS, isLive: false))

        let baiduDirect = URL(string: "https://d.pcs.baidu.com/file/movie.mp4")!
        XCTAssertTrue(CloudStreamAccelerationPolicy.shouldAccelerate(url: baiduDirect, isLive: false))

        let genericDirect = URL(string: "https://cdn.example.com/file/movie.mp4")!
        XCTAssertFalse(CloudStreamAccelerationPolicy.shouldAccelerate(url: genericDirect, isLive: false))

        let localBili = URL(string: "http://127.0.0.1:49152/bili/sess123/master.m3u8")!
        XCTAssertFalse(CloudStreamAccelerationPolicy.shouldAccelerate(url: localBili, isLive: false))
        let localCloud = URL(string: "http://127.0.0.1:49152/cloud/sess123/stream.mp4")!
        XCTAssertFalse(CloudStreamAccelerationPolicy.shouldAccelerate(url: localCloud, isLive: false))
        let localCatPawQuarkProxy = URL(string: "http://127.0.0.1:51234/proxy/quark/file/abc123")!
        XCTAssertTrue(CloudStreamAccelerationPolicy.shouldAccelerate(url: localCatPawQuarkProxy, isLive: false))
        XCTAssertFalse(CloudStreamAccelerationPolicy.shouldAccelerate(url: quarkDirect, isLive: true))
    }

    func testPlaybackEngineRouterKeepsBilibiliLoopbackHLSOnNativeAutoEvenWithCookie() {
        let biliHLS = URL(string: "http://127.0.0.1:52341/bili/abcdef0123456789/master.m3u8")!
        XCTAssertEqual(
            PlaybackEngineRouter.resolveEffectiveEngine(
                url: biliHLS,
                headers: ["Cookie": "SESSDATA=secret; bili_jct=csrf", "Referer": "https://www.bilibili.com"],
                preference: .auto
            ),
            .auto
        )

        let biliMP4 = URL(string: "http://127.0.0.1:52341/bili/abcdef0123456789/stream/durl.mp4")!
        XCTAssertEqual(
            PlaybackEngineRouter.resolveEffectiveEngine(
                url: biliMP4,
                headers: ["Cookie": "SESSDATA=secret"],
                preference: .auto
            ),
            .auto
        )

        let biliFLV = URL(string: "http://127.0.0.1:52341/bili/abcdef0123456789/stream/durl.flv")!
        XCTAssertEqual(
            PlaybackEngineRouter.resolveEffectiveEngine(url: biliFLV, headers: [:], preference: .auto),
            .ffmpeg
        )

        let cloudMP4 = URL(string: "http://127.0.0.1:52342/cloud/sess/stream.mp4")!
        XCTAssertEqual(
            PlaybackEngineRouter.resolveEffectiveEngine(url: cloudMP4, headers: [:], preference: .auto),
            .auto
        )

        let cloudMKV = URL(string: "http://127.0.0.1:52342/cloud/sess/stream.mkv")!
        XCTAssertEqual(
            PlaybackEngineRouter.resolveEffectiveEngine(url: cloudMKV, headers: [:], preference: .auto),
            .ffmpeg
        )
    }
}
