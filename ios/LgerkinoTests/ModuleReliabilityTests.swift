import XCTest
import CryptoKit
@testable import Lgerkino

final class ModuleReliabilityTests: XCTestCase {
    func testLocalFiltersNeverReturnUnmatchedFallback() {
        let item = DiscoverItem(id: "a", sourceKind: .douban, mediaType: .movie, title: "A",
                                year: 2025, genres: ["动作"], subtitle: "美国")
        let items = [item, item]
        XCTAssertTrue(DiscoverCatalogService.filterLocal(items, by: .init(genre: "喜剧")).isEmpty)
        XCTAssertTrue(DiscoverCatalogService.filterLocal(items, by: .init(region: "日本")).isEmpty)
        XCTAssertTrue(DiscoverCatalogService.filterLocal(items, by: .init(yearRange: "经典")).isEmpty)
        let filter = DiscoverCatalogFilter(genre: "动作", region: "美国", yearRange: "2025")
        XCTAssertEqual(DiscoverCatalogService.filterLocal(items, by: filter).map(\.id), ["a"])
    }

    @MainActor
    func testInvalidMusicCacheIsNotPromoted() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MusicStore(baseDirectory: root)
        let track = MusicTrack(sourceKind: .cloudDrive, sourceID: "a", title: "测试", artists: [])
        let hash = SHA256.hash(data: Data(track.id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let url = root.appendingPathComponent("MusicAutoCache/\(hash).mp3")
        try Data(repeating: 0, count: 260_000).write(to: url)
        XCTAssertEqual(store.localPlayableURL(for: track)?.path, url.path)
        do {
            _ = try await store.promoteAutoCache(track)
            XCTFail("Invalid bytes must not become a download")
        } catch {
            XCTAssertFalse(store.isDownloaded(track))
        }
        store.clearAutoCache()
        XCTAssertNil(store.localPlayableURL(for: track))
    }

    func testVariantSkipsSeparateAudioAndSelectsBestMuxedPlaylist() throws {
        let base = try XCTUnwrap(URL(string: "https://media.example/hls/index.m3u8"))
        let separate = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=900,AUDIO=\"a\"\nhi.m3u8"
        XCTAssertNil(OfflineValidation.variant(in: separate, base: base))
        let text = separate + "\n#EXT-X-STREAM-INF:BANDWIDTH=100\nlow.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=300\nmid.m3u8"
        XCTAssertEqual(OfflineValidation.variant(in: text, base: base)?.absoluteString, "https://media.example/hls/mid.m3u8")
    }

    func testLocalPlaylistRequiresEverySegment() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let list = dir.appendingPathComponent("index.m3u8")
        let segment = dir.appendingPathComponent("seg_0000.ts")
        try Data("#EXTM3U\n#EXTINF:4,\nseg_0000.ts\n#EXT-X-ENDLIST".utf8).write(to: list)
        XCTAssertFalse(OfflineValidation.localPlaylistComplete(list))
        try Data([1, 2]).write(to: segment)
        XCTAssertTrue(OfflineValidation.localPlaylistComplete(list))
        try Data().write(to: segment)
        XCTAssertFalse(OfflineValidation.localPlaylistComplete(list))
    }

    func testErrorPagesAndTruncatedResponsesAreRejected() throws {
        let url = try XCTUnwrap(URL(string: "https://media.example/video"))
        for headers in [["Content-Type": "text/html"], ["Content-Type": "application/json"], ["Content-Length": "200"]] {
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers))
            XCTAssertThrowsError(try OfflineValidation.check(response, bytes: 20))
        }
    }

    @MainActor
    func testPauseBeforeTransferSurvivesReopen() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = OfflineDownloadManager(rootDirectory: dir)
        let url = try XCTUnwrap(URL(string: "https://media.example/movie.mp4"))
        let record = manager.enqueue(title: "电影", subtitle: "正片", posterURL: "", url: url)
        manager.pause(id: record.id)
        await Task.yield()
        XCTAssertEqual(manager.records.first?.status, .paused)
        XCTAssertEqual(OfflineDownloadManager(rootDirectory: dir).records.first?.status, .paused)
    }

    func testLiveSelectionSkipsEmptyRoutesAndMalformedQualities() throws {
        let items = ["", "file:///invalid", "https://media.example/live"].map {
            AngelLiveQualityItem(roomId: "1", title: "直播", url: $0)
        }
        let selected = try XCTUnwrap(LiveStreamSelection.firstPlayable([
            AngelLivePlaybackRoute(cdn: "a", displayName: "A", qualitys: []),
            AngelLivePlaybackRoute(cdn: "b", displayName: "B", qualitys: items)
        ]))
        XCTAssertEqual(selected.route, 1)
        XCTAssertEqual(selected.quality, 2)
    }

    func testDAVHonorsMountAndRejectsForeignEntries() throws {
        let parent = try XCTUnwrap(URL(string: "https://cloud.example/dav/Shows/"))
        let xml = """
        <d:multistatus xmlns:d="DAV:">
        <d:response><d:href>/dav/Shows/A%20B.mp4</d:href><d:getcontentlength>42</d:getcontentlength></d:response>
        <d:response><d:href>Next/</d:href><d:collection/></d:response>
        <d:response><d:href>https://other.example/dav/Shows/remote</d:href></d:response>
        <d:response><d:href>/dav/Shows/</d:href></d:response>
        </d:multistatus>
        """
        let entries = try DAVDirectoryParser().parse(Data(xml.utf8), parent: parent, relativePath: "/Shows", headers: [:])
        XCTAssertEqual(entries.map(\.path), ["/Shows/A B.mp4", "/Shows/Next"])
        XCTAssertEqual(entries.first?.sizeBytes, 42)
        XCTAssertTrue(entries.last?.isFolder == true)
    }
}
