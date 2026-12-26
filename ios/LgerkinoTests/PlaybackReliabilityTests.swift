import XCTest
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
}
