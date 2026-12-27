import XCTest
import Combine
@testable import Lgerkino

final class PlaybackReliabilityTests: XCTestCase {
    private func route(_ names: [String]) -> PlayRoute {
        PlayRoute(name: "test", episodes: names.enumerated().map { i, name in
            EpisodeItem(name: name, url: "file:///test", index: i)
        })
    }

    func testEpisodeSelectionUsesIdentityInsteadOfOffset() {
        let reversed = route(["第3集预告", "第03集", "第2集", "第1集"])
        XCTAssertEqual(PlaybackSelection.index(named: "EP03", in: reversed), 1)
        XCTAssertEqual(PlaybackSelection.index(number: 1, in: reversed), 3)
        XCTAssertNil(PlaybackSelection.index(number: 4, in: reversed))
        XCTAssertNil(PlaybackSelection.index(number: 3, in: route(["第3集 上", "第3集 下"])))
        let options = [route(["01", "02"]), reversed]
        XCTAssertEqual(PlaybackSelection.find(number: 2, routes: options, preferred: 1)?.route, 1)
        XCTAssertEqual(PlaybackSelection.find(number: 3, routes: options, preferred: 0)?.episode, 1)
    }

    func testResumeBoundary() {
        XCTAssertFalse(PlaybackSelection.finished(949, 1000))
        XCTAssertTrue(PlaybackSelection.finished(950, 1000))
        XCTAssertTrue(PlaybackSelection.finished(955, 1000))
        XCTAssertFalse(PlaybackSelection.finished(955, 0))
    }

    @MainActor
    func testHistoryCacheInvalidatesAfterEdits() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LocalStore(storageDirectory: folder)
        XCTAssertTrue(store.history.isEmpty)
        var item = WatchHistoryItem(id: "test", siteId: "a", siteName: "A", vodId: "1",
                                    vodName: "Test", vodPic: "", routeName: "main", routeIndex: 0,
                                    episodeName: "01", episodeIndex: 0, position: 20, duration: 100, updatedAt: 1)
        store.upsertHistory(item, immediate: true)
        XCTAssertEqual(store.history.first?.position, 20)
        item.position = 40
        store.upsertHistory(item, immediate: true)
        XCTAssertEqual(store.history.first?.position, 40)
        store.removeHistory(id: "test")
        XCTAssertTrue(store.history.isEmpty)
    }

    func testInvalidDownloadsCannotComplete() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/movie.mp4"))
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                   headerFields: ["Content-Length": "100"]))
        let forbidden = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil))
        XCTAssertThrowsError(try OfflineValidation.check(forbidden, bytes: 100))
        XCTAssertThrowsError(try OfflineValidation.check(response, bytes: 0))
        XCTAssertThrowsError(try OfflineValidation.check(response, bytes: 99))
        XCTAssertNoThrow(try OfflineValidation.check(response, bytes: 100))
        let simple = "#EXTM3U\n#EXTINF:5,\na.ts\n#EXT-X-ENDLIST"
        XCTAssertTrue(OfflineValidation.supportsPlaylist(simple))
        XCTAssertFalse(OfflineValidation.supportsPlaylist("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nvideo.m3u8"))
        XCTAssertFalse(OfflineValidation.supportsPlaylist(simple + "\n#EXT-X-MAP:URI=\"remote.mp4\""))
    }

    func testOfflineInitializationFilesAreLocalAndRequired() throws {
        let map = "#EXT-X-MAP:URI=\"init.mp4?key=a,b\""
        let raw = "#EXTM3U\n\(map)\n#EXTINF:4,\na.m4s\n#EXT-X-DISCONTINUITY\n\(map)\n#EXTINF:3,\nb.m4s\n#EXT-X-ENDLIST"
        XCTAssertTrue(OfflineValidation.supportsPlaylist(raw))
        XCTAssertFalse(OfflineValidation.supportsPlaylist(raw.replacingOccurrences(of: map, with: map + ",BYTERANGE=\"12@0\"")))
        XCTAssertFalse(OfflineValidation.supportsPlaylist(raw.replacingOccurrences(of: map, with: "#EXT-X-KEY:METHOD=AES-128")))
        let plan = OfflineHLSRewriter.rewriteForLocalStorage(sanitizedPlaylist: raw)
        XCTAssertEqual(plan.segmentURLs.map { $0.remoteURL }, ["init.mp4?key=a,b", "a.m4s", "b.m4s"])
        XCTAssertFalse(plan.localPlaylist.contains("?key"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("local.m3u8")
        try Data(plan.localPlaylist.utf8).write(to: file)
        for part in plan.segmentURLs.reversed() {
            XCTAssertFalse(OfflineValidation.localPlaylistComplete(file))
            try Data([1]).write(to: dir.appendingPathComponent(part.localName))
        }
        XCTAssertTrue(OfflineValidation.localPlaylistComplete(file))
    }

    @MainActor
    func testBatchPauseAndSelectiveRecovery() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = try XCTUnwrap(URL(string: "https://example.invalid/show.m3u8"))
        let failed = OfflineDownloadRecord(title: "剧集", subtitle: "1", posterURL: "", kind: .hlsPlaylist,
                                           sourceURL: url.absoluteString, status: .failed, progress: 0.4, byteSize: 800)
        try JSONEncoder().encode([failed]).write(to: dir.appendingPathComponent("index.json"))
        let manager = OfflineDownloadManager(rootDirectory: dir)
        for number in 2...4 {
            _ = manager.enqueue(title: "剧集", subtitle: String(number), posterURL: "", url: url)
        }
        manager.pauseAll()
        XCTAssertEqual(manager.records.filter { $0.status == .paused }.count, 3)
        XCTAssertEqual(manager.records.last?.status, .failed)
        let reused = manager.enqueue(title: "剧集", subtitle: "1", posterURL: "", url: url)
        XCTAssertEqual(reused.id, failed.id)
        XCTAssertEqual(reused.byteSize, 800)
        XCTAssertEqual(manager.records.count, 4)
        manager.resumeAll(.paused)
        // This synchronous MainActor turn still owns both cancelling writers.
        XCTAssertEqual(manager.records.filter { $0.status == .queued }.count, 4)
        manager.pauseAll()
        let restored = OfflineDownloadManager(rootDirectory: dir)
        XCTAssertEqual(restored.records.count, 4)
        XCTAssertTrue(restored.records.allSatisfy { $0.status == .paused })
        restored.resumeAll(.paused)
        XCTAssertEqual(restored.records.filter { $0.status == .downloading }.count, 2)
        XCTAssertEqual(restored.records.filter { $0.status == .queued }.count, 2)
        restored.pauseAll()
    }

    @MainActor
    func testImmediateResumeWaitsForCancelledWriters() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = OfflineDownloadManager(rootDirectory: dir)
        let url = dir.appendingPathComponent("missing.mp4")
        for number in 1...3 {
            manager.enqueue(title: "剧集", subtitle: String(number), posterURL: "", url: url)
        }
        manager.pauseAll()
        let restarted = expectation(description: "Both download slots restart after cancellation")
        let observation = manager.$records
            .filter { $0.filter { $0.status == .downloading }.count == 2 }
            .first()
            .sink { _ in restarted.fulfill() }
        manager.resumeAll(.paused)
        XCTAssertTrue(manager.records.allSatisfy { $0.status == .queued })
        await fulfillment(of: [restarted], timeout: 5)
        observation.cancel()
        manager.pauseAll()
    }
}
