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
        XCTAssertEqual(container.glassTheme, .obsidian)
        XCTAssertTrue(container.isCinemaAggregatedMode)

        container.toggleGlassTheme()
        XCTAssertEqual(container.glassTheme, .translucent)
        container.isCinemaAggregatedMode = false

        let reloaded = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(reloaded.glassTheme, .translucent)
        XCTAssertFalse(reloaded.isCinemaAggregatedMode)
    }
}
