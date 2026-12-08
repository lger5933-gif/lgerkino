import XCTest
@testable import Lgerkino

final class Phase13OfflineCacheAndYingxiaCLITests: XCTestCase {

    func testOfflineHLSRewriterGeneratesLocalRelativePlaylist() {
        let sanitized = """
        #EXTM3U
        #EXT-X-TARGETDURATION:6
        #EXTINF:5.0,
        https://cdn.example.com/hls/a.ts
        #EXTINF:5.0,
        https://cdn.example.com/hls/b.m4s
        #EXT-X-ENDLIST
        """

        let rewritten = OfflineHLSRewriter.rewriteForLocalStorage(sanitizedPlaylist: sanitized)
        XCTAssertEqual(rewritten.segmentURLs.count, 2)
        XCTAssertEqual(rewritten.segmentURLs[0].localName, "seg_0000.ts")
        XCTAssertEqual(rewritten.segmentURLs[1].localName, "seg_0001.m4s")
        XCTAssertTrue(rewritten.localPlaylist.contains("seg_0000.ts"))
        XCTAssertTrue(rewritten.localPlaylist.contains("seg_0001.m4s"))
        XCTAssertFalse(rewritten.localPlaylist.contains("https://cdn.example.com"))
    }

    @MainActor
    func testOfflineDownloadManagerPersistsIndexAndDanmuSnapshot() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LgerkinoOfflineTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = OfflineDownloadManager(rootDirectory: tempDir)
        let snapshot = [
            OfflineDanmuSnapshotItem(time: 12.5, text: "前方高能", colorHex: 0xFF4D88),
            OfflineDanmuSnapshotItem(time: 30.0, text: "4K画质真清晰", colorHex: 0xFFFFFF)
        ]

        let rec = OfflineDownloadRecord(
            id: "test-bili-1",
            title: "测试离线视频",
            subtitle: "P1",
            posterURL: "",
            kind: .bilibili,
            sourceURL: "https://example.com/test.mp4",
            status: .completed,
            progress: 1.0,
            byteSize: 2048
        )
        let relPath = try manager.saveDanmuSnapshot(snapshot, for: rec.id)
        var recWithDanmu = rec
        recWithDanmu.danmuRelativePath = relPath

        let loaded = manager.loadDanmuSnapshot(for: recWithDanmu)
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded[0].text, "前方高能")
        XCTAssertEqual(loaded[1].time, 30.0)
    }

    func testCloudFileNaturalSorterOrdersEpisodesNaturally() {
        let input = ["Show.S01E10.mkv", "Show.S01E2.mkv", "Show.S01E1.mkv"]
        let sorted = CloudFileNaturalSorter.sortNames(input)
        XCTAssertEqual(sorted, ["Show.S01E1.mkv", "Show.S01E2.mkv", "Show.S01E10.mkv"])
        XCTAssertTrue(CloudFileNaturalSorter.isVideoFileName("Movie.2026.mkv"))
        XCTAssertTrue(CloudFileNaturalSorter.isSubtitleFileName("Movie.2026.ass"))
        XCTAssertFalse(CloudFileNaturalSorter.isVideoFileName("readme.txt"))
    }

    func testYingxiaDevHostPolicyEnforcesPrivateLANAllowlist() {
        XCTAssertTrue(YingxiaDevHostPolicy.isPrivateLANOrLoopback(host: "127.0.0.1"))
        XCTAssertTrue(YingxiaDevHostPolicy.isPrivateLANOrLoopback(host: "localhost"))
        XCTAssertTrue(YingxiaDevHostPolicy.isPrivateLANOrLoopback(host: "192.168.1.42"))
        XCTAssertTrue(YingxiaDevHostPolicy.isPrivateLANOrLoopback(host: "10.0.0.8"))
        XCTAssertTrue(YingxiaDevHostPolicy.isPrivateLANOrLoopback(host: "172.16.5.2"))
        XCTAssertTrue(YingxiaDevHostPolicy.isPrivateLANOrLoopback(host: "172.31.255.1"))
        XCTAssertTrue(YingxiaDevHostPolicy.isPrivateLANOrLoopback(host: "macbook.local"))

        // Public hosts must ALWAYS be rejected
        XCTAssertFalse(YingxiaDevHostPolicy.isPrivateLANOrLoopback(host: "yingxia.getmegaportal.com"))
        XCTAssertFalse(YingxiaDevHostPolicy.isPrivateLANOrLoopback(host: "8.8.8.8"))
        XCTAssertFalse(YingxiaDevHostPolicy.isPrivateLANOrLoopback(host: "172.32.0.1"))
        XCTAssertFalse(YingxiaDevHostPolicy.isPrivateLANOrLoopback(host: "192.169.1.1"))
    }

    func testYingxiaDevConfigParsesOnlyForPrivateLANSubscriptions() {
        let json = """
        {
          "yingxiaDev": { "token": "dev-secret-123", "revision": 7 },
          "sites": []
        }
        """
        let lanURL = URL(string: "http://192.168.1.88:3456/config.json")!
        let parsed = YingxiaDevConfig.parse(fromSubscriptionJSON: Data(json.utf8), subscriptionURL: lanURL)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.token, "dev-secret-123")
        XCTAssertEqual(parsed?.revision, 7)
        XCTAssertEqual(parsed?.baseURL.absoluteString, "http://192.168.1.88:3456")

        let publicURL = URL(string: "https://example.com/config.json")!
        let rejected = YingxiaDevConfig.parse(fromSubscriptionJSON: Data(json.utf8), subscriptionURL: publicURL)
        XCTAssertNil(rejected)
    }
}
