import XCTest
import Combine
@testable import Lgerkino
import SwiftUI

final class Phase0CoreTests: XCTestCase {
    // MARK: - DesignSystem Color Parsing

    func testColorHexStringParsing() {
        XCTAssertNotNil(Color(hexString: "#090A0D"))
        XCTAssertNotNil(Color(hexString: "E5A95C"))
        XCTAssertNotNil(Color(hexString: "#E5A95C29"))
        XCTAssertNil(Color(hexString: "#FFF"))
        XCTAssertNil(Color(hexString: "not-a-hex"))
    }

    // MARK: - Desktop Protocol JSON Interop

    func testVodItemDesktopSnakeCaseDecoding() throws {
        let json = """
        {
          "siteId": "sub1::douban",
          "siteName": "豆瓣高分",
          "vod_id": "1292052",
          "vod_name": "肖申克的救赎",
          "vod_pic": "https://example.com/poster.jpg",
          "vod_remarks": "4K HDR",
          "vod_year": "1994",
          "vod_area": "美国",
          "type_name": "剧情"
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(VodItem.self, from: json)
        XCTAssertEqual(decoded.id, "sub1::douban::1292052")
        XCTAssertEqual(decoded.vodName, "肖申克的救赎")
        XCTAssertEqual(decoded.vodRemarks, "4K HDR")
        XCTAssertEqual(decoded.vodYear, "1994")
        XCTAssertEqual(decoded.typeName, "剧情")

        let reencoded = try JSONEncoder().encode(decoded)
        let roundTrip = try JSONDecoder().decode(VodItem.self, from: reencoded)
        XCTAssertEqual(roundTrip, decoded)
    }

    func testWatchHistoryProgressFractionClamping() {
        let normal = WatchHistoryItem(
            id: "s::1",
            siteId: "s",
            siteName: "Site",
            vodId: "1",
            vodName: "Demo",
            vodPic: "",
            routeName: "线路1",
            routeIndex: 0,
            episodeName: "第1集",
            episodeIndex: 0,
            position: 450,
            duration: 1800,
            speed: 1.5,
            updatedAt: 1700000000
        )
        XCTAssertEqual(normal.progressFraction, 0.25, accuracy: 0.0001)

        var zeroDuration = normal
        zeroDuration.duration = 0
        XCTAssertEqual(zeroDuration.progressFraction, 0)

        var overflow = normal
        overflow.position = 9999
        XCTAssertEqual(overflow.progressFraction, 1.0)
    }

    func testDanmuDefaultSettingsMatchDesktopExpectations() {
        let defaults = DanmuSettings.default
        XCTAssertTrue(defaults.enabled)
        XCTAssertEqual(defaults.servers.count, 1)
        XCTAssertEqual(defaults.servers.first?.url, "https://api.dandanplay.net")
        XCTAssertEqual(defaults.displayPosition, .top)
    }

    // MARK: - AppContainer Persistence

    @MainActor
    func testAppContainerPersistsUserPreferences() {
        let suiteName = "com.lgerkino.tests.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let container = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(container.selectedTab, .watchNow)
        XCTAssertEqual(container.preferredHoldSpeed, 2.0)

        var broadcasts = 0
        var selections: [AppTab] = []
        let global = container.objectWillChange.sink { broadcasts += 1 }
        let navigation = container.tabSelection.$value.sink { selections.append($0) }
        withExtendedLifetime((global, navigation)) {
            container.selectTab(.bilibili)
            container.setTabNavigationDepth(0, for: .bilibili)
            container.selectTab(.bilibili)
            XCTAssertEqual(selections, [.watchNow, .bilibili])
            XCTAssertEqual(broadcasts, 0)
        }
        container.preferredHoldSpeed = 2.5
        container.hapticsEnabled = false
        container.autoEnterPiP = false

        let reloaded = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(reloaded.preferredHoldSpeed, 2.5)
        XCTAssertFalse(reloaded.hapticsEnabled)
        XCTAssertFalse(reloaded.autoEnterPiP)
    }

    @MainActor
    func testBackgroundLaunchPreservesBackupAndMusicState() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var cinema = CinemaStoreDocument(settings: DesktopAppSettingsSnapshot(danmu: .default))
        cinema.lastSiteId = "saved"
        try CinemaBackupCodec.encode(cinema).write(to: dir.appendingPathComponent("cinema-store.json.bak"))
        try Data("broken".utf8).write(to: dir.appendingPathComponent("cinema-store.json"))
        var music = MusicStoreDocument.empty
        music.lastPlaybackPosition = 42
        try JSONEncoder().encode(music).write(to: dir.appendingPathComponent("music_store_v1.json"))
        let (launch, document) = await Task.detached {
            (LocalStore.readLaunchData(storageDirectory: dir), MusicStore.readDocument(baseDirectory: dir))
        }.value
        XCTAssertEqual(LocalStore(launch: launch).document.lastSiteId, "saved")
        XCTAssertEqual(document.lastPlaybackPosition, 42)
    }

    func testRoadmapContainsSevenPhasesWithPhase0Ready() {
        XCTAssertEqual(MilestoneStatus.roadmap.count, 7)
        XCTAssertTrue(MilestoneStatus.roadmap.first?.isReady == true)
    }
}
