import XCTest
import Combine
@testable import Lgerkino

final class Phase5SearchAndOptimizationTests: XCTestCase {

    // MARK: - Helpers

    private func makeSite(id: String, name: String, searchable: Bool = true) -> SiteConfig {
        SiteConfig(
            id: id,
            subscriptionId: "sub1",
            subscriptionName: "主力源",
            subscriptionType: .tvbox,
            key: id,
            name: name,
            api: "https://example.com/\(id)",
            searchable: searchable,
            filterable: true,
            quickSearch: true,
            hidden: false,
            order: 0
        )
    }

    private func makePlugin(key: String, platform: String, name: String, installed: Bool = true) -> AngelLivePluginMeta {
        AngelLivePluginMeta(
            key: key,
            sourceId: "angel1",
            sourceName: "默认直播源",
            pluginId: platform,
            platform: platform,
            platformName: name,
            version: "1.0.0",
            zipURL: "https://example.com/\(platform).zip",
            supportsSearch: true,
            installed: installed
        )
    }

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "com.lgerkino.tests.phase5.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    // MARK: - Global Concurrent Streaming Search Tests

    @MainActor
    func testBulkExclusionPublishesOnceAndRejectsLateResults() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let sites = (0..<8).map { makeSite(id: String($0), name: "Site \($0)") }
        let providers = SearchSourceProviders(
            listVodSites: { sites }, listLivePlugins: { [] },
            searchVodSite: { site, keyword in
                [VodItem(siteId: site.id, siteName: site.name, vodId: "1", vodName: keyword, vodPic: "")]
            },
            searchLivePlugin: { _, _ in [] }, searchBiliVideos: { _ in [] }, searchBiliBangumi: { _ in [] }
        )
        let aggregator = SearchAggregator(providers: providers, userDefaults: defaults)
        var updates = 0
        let token = aggregator.$excludedSourceIds.dropFirst().sink { _ in updates += 1 }
        aggregator.search(keyword: "Example", scope: .vod)
        aggregator.setSourcesEnabled(sites.dropFirst().map { "vod::\($0.id)" }, enabled: false)
        await aggregator.waitForCurrentSearch()
        withExtendedLifetime(token) {
            XCTAssertEqual(updates, 1)
            XCTAssertEqual(aggregator.groups.map(\.sourceId), ["vod::0"])
            XCTAssertEqual(aggregator.completedSourceCount, aggregator.totalSourceCount)
        }
    }

    @MainActor
    func testConcurrentStreamingAggregationAcrossVodLiveAndBilibili() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let siteA = makeSite(id: "siteA", name: "蓝光影院")
        let siteHiddenUtility = SiteConfig(
            id: "sub1::push_agent",
            subscriptionId: "sub1",
            subscriptionName: "主力源",
            subscriptionType: .tvbox,
            key: "push_agent",
            name: "推送",
            api: "csp_Push",
            searchable: true,
            filterable: false,
            quickSearch: false
        )
        let biliPlugin = makePlugin(key: "angel::bili", platform: "bilibili", name: "哔哩哔哩", installed: true)
        let uninstalledPlugin = makePlugin(key: "angel::huya", platform: "huya", name: "虎牙", installed: false)

        let providers = SearchSourceProviders(
            listVodSites: { [siteA, siteHiddenUtility] },
            listLivePlugins: { [biliPlugin, uninstalledPlugin] },
            searchVodSite: { site, keyword in
                [
                    VodItem(siteId: site.id, siteName: site.name, vodId: "2", vodName: "番外：\(keyword)", vodPic: ""),
                    VodItem(siteId: site.id, siteName: site.name, vodId: "1", vodName: keyword, vodPic: ""),
                    // Duplicate id should be deduplicated
                    VodItem(siteId: site.id, siteName: site.name, vodId: "1", vodName: keyword, vodPic: "")
                ]
            },
            searchLivePlugin: { plugin, keyword in
                [
                    AngelLiveRoom(
                        pluginKey: plugin.key,
                        platform: plugin.platform,
                        platformName: plugin.platformName,
                        roomId: "10086",
                        userName: "主播测试",
                        roomTitle: "\(keyword) 直播间"
                    )
                ]
            },
            searchBiliVideos: { keyword in
                [
                    BiliVideoCard(
                        bvid: "BV1xx411c7mD",
                        aid: 1001,
                        title: "\(keyword) 4K HDR 剪辑",
                        cover: "",
                        durationSeconds: 320,
                        authorName: "UP主"
                    )
                ]
            },
            searchBiliBangumi: { keyword in
                [
                    BiliBangumiCard(
                        seasonId: 28228,
                        title: keyword,
                        cover: "",
                        badge: "番剧",
                        indexShow: "全12话",
                        score: "9.8"
                    )
                ]
            }
        )

        let aggregator = SearchAggregator(providers: providers, userDefaults: defaults)
        aggregator.search(keyword: "星际穿越", scope: .all)
        await aggregator.waitForCurrentSearch()

        XCTAssertFalse(aggregator.isSearching)
        XCTAssertEqual(aggregator.totalSourceCount, 4) // 1 VOD + 1 installed Live + Bili Video + Bili Bangumi
        XCTAssertEqual(aggregator.completedSourceCount, 4)
        XCTAssertEqual(aggregator.timedOutSourceCount, 0)

        XCTAssertEqual(aggregator.hitCount(for: .vod), 2)
        XCTAssertEqual(aggregator.hitCount(for: .live), 1)
        XCTAssertEqual(aggregator.hitCount(for: .bilibili), 2)
        XCTAssertEqual(aggregator.hitCount(for: .all), 5)

        // Exact title match should rank ahead of partial match inside VOD group
        let vodGroup = aggregator.groups(for: .vod).first
        XCTAssertEqual(vodGroup?.items.first?.title, "星际穿越")

        aggregator.search(keyword: "星际穿越", scope: .bilibili)
        await aggregator.waitForCurrentSearch()
        XCTAssertEqual(aggregator.hitCount(for: .vod), 0)
        aggregator.selectScope(.all)
        await aggregator.waitForCurrentSearch()
        XCTAssertEqual(aggregator.hitCount(for: .all), 5)
        let id = aggregator.requestID
        aggregator.selectScope(.vod)
        XCTAssertEqual(aggregator.requestID, id)
    }

    @MainActor
    func testRetryPreservesSuccessfulSourcesAndHistory() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fastSite = makeSite(id: "fast", name: "极速源")
        let slowSite = makeSite(id: "slow", name: "卡顿死站")

        let providers = SearchSourceProviders(
            listVodSites: { [fastSite, slowSite] },
            listLivePlugins: { [] },
            searchVodSite: { site, keyword in
                if site.id == "slow" {
                    throw URLError(.timedOut)
                }
                return [
                    VodItem(siteId: site.id, siteName: site.name, vodId: "v1", vodName: keyword, vodPic: "")
                ]
            },
            searchLivePlugin: { _, _ in [] },
            searchBiliVideos: { _ in [] },
            searchBiliBangumi: { _ in [] }
        )

        let aggregator = SearchAggregator(providers: providers, userDefaults: defaults, config: SearchAggregatorConfig())
        aggregator.search(keyword: "测试", scope: .vod)
        await aggregator.waitForCurrentSearch()
        let history = aggregator.recentQueries
        aggregator.retryIncomplete(in: .vod)
        XCTAssertTrue(aggregator.isSearching)
        XCTAssertEqual(aggregator.hitCount(for: .vod), 1)
        await aggregator.waitForCurrentSearch()
        XCTAssertEqual(aggregator.hitCount(for: .vod), 1)
        XCTAssertEqual(aggregator.recentQueries, history)
        XCTAssertFalse(aggregator.isSearching)
    }

    @MainActor
    func testTimeoutCircuitBreakerDoesNotBlockFastSources() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fastSite = makeSite(id: "fast", name: "极速源")
        let slowSite = makeSite(id: "slow", name: "卡顿死站")

        let providers = SearchSourceProviders(
            listVodSites: { [fastSite, slowSite] },
            listLivePlugins: { [] },
            searchVodSite: { site, keyword in
                if site.id == "slow" {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                }
                return [
                    VodItem(siteId: site.id, siteName: site.name, vodId: "v1", vodName: keyword, vodPic: "")
                ]
            },
            searchLivePlugin: { _, _ in [] },
            searchBiliVideos: { _ in [] },
            searchBiliBangumi: { _ in [] }
        )

        let config = SearchAggregatorConfig(
            maxConcurrentSources: 3,
            vodTimeoutSeconds: 0.15,
            liveTimeoutSeconds: 0.15,
            bilibiliTimeoutSeconds: 0.15
        )

        let aggregator = SearchAggregator(providers: providers, userDefaults: defaults, config: config)
        aggregator.search(keyword: "沙丘", scope: .vod)
        await aggregator.waitForCurrentSearch()

        XCTAssertFalse(aggregator.isSearching)
        XCTAssertEqual(aggregator.hitCount(for: .vod), 1)
        XCTAssertEqual(aggregator.timedOutSourceCount, 1)

        let slowStatus = aggregator.sourceProgress.first { $0.sourceId == "vod::slow" }?.status
        if case .timedOut = slowStatus {
            // Expected timeout circuit-breaker state
        } else {
            XCTFail("Expected slow site to trip .timedOut, got \(String(describing: slowStatus))")
        }
    }

    @MainActor
    func testSourceExclusionAndRecentQueryPersistence() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let siteA = makeSite(id: "siteA", name: "站点A")
        let siteB = makeSite(id: "siteB", name: "站点B")

        let providers = SearchSourceProviders(
            listVodSites: { [siteA, siteB] },
            listLivePlugins: { [] },
            searchVodSite: { site, keyword in
                [VodItem(siteId: site.id, siteName: site.name, vodId: "1", vodName: keyword, vodPic: "")]
            },
            searchLivePlugin: { _, _ in [] },
            searchBiliVideos: { _ in [] },
            searchBiliBangumi: { _ in [] }
        )

        let config = SearchAggregatorConfig(maxHistoryCount: 3)
        let aggregator = SearchAggregator(providers: providers, userDefaults: defaults, config: config)
        aggregator.setSourceExcluded("vod::siteB", excluded: true)

        for term in ["黑神话", "进击的巨人", "奥本海默", "星际穿越"] {
            aggregator.search(keyword: term, scope: .vod)
            await aggregator.waitForCurrentSearch()
        }

        XCTAssertEqual(aggregator.recentQueries, ["星际穿越", "奥本海默", "进击的巨人"])
        XCTAssertEqual(aggregator.totalSourceCount, 1)
        XCTAssertEqual(aggregator.groups.first?.sourceId, "vod::siteA")

        // Verify persistence across new SearchAggregator instance
        let reloaded = SearchAggregator(providers: providers, userDefaults: defaults, config: config)
        XCTAssertEqual(reloaded.recentQueries, ["星际穿越", "奥本海默", "进击的巨人"])
        XCTAssertTrue(reloaded.isSourceExcluded("vod::siteB"))

        reloaded.restoreAllExcludedSources()
        XCTAssertFalse(reloaded.isSourceExcluded("vod::siteB"))
    }

    @MainActor
    func testCustomSourceSelectionHonorsExactChosenVodSitesBeyondDefaultCap() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let sites = (1...25).map { idx in
            makeSite(id: "s\(idx)", name: "站点\(idx)")
        }

        let providers = SearchSourceProviders(
            listVodSites: { sites },
            listLivePlugins: { [] },
            searchVodSite: { site, keyword in
                [VodItem(siteId: site.id, siteName: site.name, vodId: "v1", vodName: keyword, vodPic: "")]
            },
            searchLivePlugin: { _, _ in [] },
            searchBiliVideos: { _ in [] },
            searchBiliBangumi: { _ in [] }
        )

        let aggregator = SearchAggregator(providers: providers, userDefaults: defaults)

        // Default mode caps VOD sites at 18
        aggregator.search(keyword: "测试", scope: .vod)
        await aggregator.waitForCurrentSearch()
        XCTAssertEqual(aggregator.totalSourceCount, 18)

        // Exclude all, then explicitly enable only 2 sites beyond index 18 (#21 and #25)
        aggregator.excludeAllConfigurableSources()
        aggregator.setSourceExcluded("vod::s21", excluded: false)
        aggregator.setSourceExcluded("vod::s25", excluded: false)

        aggregator.search(keyword: "测试", scope: .vod)
        await aggregator.waitForCurrentSearch()
        XCTAssertEqual(aggregator.totalSourceCount, 2)
        XCTAssertEqual(Set(aggregator.groups.map(\.sourceId)), ["vod::s21", "vod::s25"])

        // Enable all 25 sites under custom mode -> must query all 25 without 18-cap truncation
        aggregator.enableAllConfigurableSources()
        aggregator.search(keyword: "测试", scope: .vod)
        await aggregator.waitForCurrentSearch()
        XCTAssertEqual(aggregator.totalSourceCount, 25)
    }

    func testDirectBvidDetectionAndRelevanceScoring() {
        XCTAssertEqual(SearchQueryHelpers.extractBvid(from: "BV1xx411c7mD"), "BV1xx411c7mD")
        XCTAssertEqual(
            SearchQueryHelpers.extractBvid(from: "https://www.bilibili.com/video/BV1GJ411x7h7/?p=1"),
            "BV1GJ411x7h7"
        )
        XCTAssertNil(SearchQueryHelpers.extractBvid(from: "普通关键词 2026"))

        let exact = SearchQueryHelpers.relevanceScore(title: "星际穿越", query: "星际穿越")
        let prefix = SearchQueryHelpers.relevanceScore(title: "星际穿越 4K 蓝光", query: "星际穿越")
        let contains = SearchQueryHelpers.relevanceScore(title: "重温星际穿越原声", query: "星际穿越")
        let unrelated = SearchQueryHelpers.relevanceScore(title: "纪录片", query: "星际穿越")

        XCTAssertGreaterThan(exact, prefix)
        XCTAssertGreaterThan(prefix, contains)
        XCTAssertGreaterThan(contains, unrelated)
    }

    // MARK: - High-Density Danmu Rate Limiter (>80/sec)

    @MainActor
    func testHighDensityDanmuRateLimiterBackpressure() {
        var limiter = DanmuRateLimiter(maxBulletsPerSecond: 80, windowSeconds: 1.0)
        var admitted = 0
        for i in 0..<120 {
            let t = 100.0 + Double(i) * 0.004 // 120 bullets within 0.48s (>240/sec storm)
            if limiter.shouldAdmit(at: t) {
                admitted += 1
            }
        }
        XCTAssertEqual(admitted, 80)
        XCTAssertEqual(limiter.droppedCount, 40)

        // Once the 1-second sliding window passes, bullets are smoothly admitted again
        XCTAssertTrue(limiter.shouldAdmit(at: 101.2))

        // Verify DanmuEngine integrates rate limiting and publishes backpressure drop count
        let engine = DanmuEngine(maxRealtimeBulletsPerSecond: 5)
        var emittedCount = 0
        for i in 0..<12 {
            let ok = engine.emitRealtimeBullet(
                DanmuItem(time: 0, text: "弹幕风暴 #\(i)"),
                at: 500.0 + Double(i) * 0.01
            )
            if ok { emittedCount += 1 }
        }
        XCTAssertEqual(emittedCount, 5)
        XCTAssertEqual(engine.droppedForBackpressureCount, 7)

        XCTAssertEqual(DanmuRateLimiter.recommendedRateLimit(thermalState: .nominal, isLowPowerMode: false), 80)
        XCTAssertEqual(DanmuRateLimiter.recommendedRateLimit(thermalState: .serious, isLowPowerMode: false), 45)
        XCTAssertEqual(DanmuRateLimiter.recommendedRateLimit(thermalState: .nominal, isLowPowerMode: true), 45)
    }

    // MARK: - Thermal Buffer Policy & Responsive iPad Split View Metrics

    func testThermalPlaybackPolicyAndLayoutMetrics() {
        let normalVod = PlaybackThermalPolicy.resolve(isLive: false, thermalState: .nominal, isLowPowerMode: false)
        XCTAssertTrue(normalVod.preferHardwareDecode)
        XCTAssertEqual(normalVod.preferredForwardBufferDuration, 15.0)
        XCTAssertEqual(normalVod.maxBufferDuration, 30.0)
        XCTAssertTrue(normalVod.allowProMotion120Hz)

        let hotVod = PlaybackThermalPolicy.resolve(isLive: false, thermalState: .serious, isLowPowerMode: false)
        XCTAssertTrue(hotVod.preferHardwareDecode)
        XCTAssertLessThan(hotVod.maxBufferDuration, normalVod.maxBufferDuration)
        XCTAssertFalse(hotVod.allowProMotion120Hz)

        let liveNormal = PlaybackThermalPolicy.resolve(isLive: true, thermalState: .nominal, isLowPowerMode: false)
        let liveLowPower = PlaybackThermalPolicy.resolve(isLive: true, thermalState: .nominal, isLowPowerMode: true)
        XCTAssertEqual(liveNormal.maxBufferDuration, 10.0)
        XCTAssertEqual(liveLowPower.maxBufferDuration, 6.0)

        // Responsive iPhone / iPad Split View / Full-Screen iPad column metrics
        XCTAssertEqual(KinoLayoutMetrics.posterColumnCount(forWidth: 361), 3)  // iPhone
        XCTAssertEqual(KinoLayoutMetrics.posterColumnCount(forWidth: 520), 4)  // iPad 1/2 Split View
        XCTAssertEqual(KinoLayoutMetrics.posterColumnCount(forWidth: 760), 5)  // iPad 11" landscape detail
        XCTAssertEqual(KinoLayoutMetrics.posterColumnCount(forWidth: 1020), 6) // iPad 13" landscape

        XCTAssertEqual(KinoLayoutMetrics.wideCardColumnCount(forWidth: 361), 2)
        XCTAssertEqual(KinoLayoutMetrics.wideCardColumnCount(forWidth: 820), 3)
        XCTAssertEqual(KinoLayoutMetrics.wideCardColumnCount(forWidth: 1100), 4)

        XCTAssertFalse(KinoLayoutMetrics.shouldUseSidebarShell(isRegular: false, windowWidth: 393))
        XCTAssertFalse(KinoLayoutMetrics.shouldUseSidebarShell(isRegular: true, windowWidth: 560))
        XCTAssertTrue(KinoLayoutMetrics.shouldUseSidebarShell(isRegular: true, windowWidth: 1024))
    }

    // MARK: - LRU Disk Cache Pruning & V1 Roadmap

    func testDiskCacheLRUPruningRemovesOldestFilesFirst() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-lru-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let oldURL = tempDir.appendingPathComponent("old.bin")
        let midURL = tempDir.appendingPathComponent("mid.bin")
        let newURL = tempDir.appendingPathComponent("new.bin")

        let payload = Data(repeating: 0xAB, count: 1024)
        try payload.write(to: oldURL)
        try payload.write(to: midURL)
        try payload.write(to: newURL)

        let now = Date()
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-300)], ofItemAtPath: oldURL.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-150)], ofItemAtPath: midURL.path)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: newURL.path)

        XCTAssertEqual(KinoImageCache.directorySizeBytes(at: tempDir), 3072)

        let removed = KinoImageCache.pruneDirectory(at: tempDir, maxBytes: 1500)
        XCTAssertEqual(removed, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: midURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newURL.path))
        XCTAssertEqual(KinoImageCache.directorySizeBytes(at: tempDir), 1024)
    }

    func testAllRoadmapMilestonesAreReady() {
        XCTAssertEqual(MilestoneStatus.roadmap.count, 7)
        XCTAssertTrue(MilestoneStatus.roadmap.allSatisfy(\.isReady))
    }
}
