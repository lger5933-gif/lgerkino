import XCTest
@testable import Lgerkino

final class MusicCoreTests: XCTestCase {
    func testYRCLyricsParseAndBinarySearch() {
        let yrc = """
        [1000,3000](1000,1000,0)一群(2000,1000,0)嗜血的(3000,1000,0)蚂蚁
        [5000,2500](5000,1200,0)我面无表情(6200,1300,0)看孤独的风景
        """
        let tlyric = """
        [00:05.00]Expressionless, watching a lonely view
        """
        let doc = MusicLyricDocument.parse(yrc: yrc, lrc: nil, tlyric: tlyric)
        XCTAssertTrue(doc.hasWordTiming)
        XCTAssertTrue(doc.hasTranslation)
        XCTAssertEqual(doc.lines.count, 2)
        XCTAssertEqual(doc.lines[0].words.count, 3)
        XCTAssertEqual(doc.lines[1].text, "我面无表情看孤独的风景")
        XCTAssertEqual(doc.lines[1].translation, "Expressionless, watching a lonely view")
        XCTAssertEqual(doc.activeLineIndex(at: 0.2), nil)
        XCTAssertEqual(doc.activeLineIndex(at: 1.5), 0)
        XCTAssertEqual(doc.activeLineIndex(at: 5.8), 1)
    }

    func testLRCLyricsParseMultipleTimestamps() {
        let lrc = """
        [00:12.50][01:02.50]有时候 有时候
        [00:16.00]我会相信一切有尽头
        """
        let doc = MusicLyricDocument.parse(yrc: nil, lrc: lrc, tlyric: nil)
        XCTAssertFalse(doc.hasWordTiming)
        XCTAssertEqual(doc.lines.count, 3)
        XCTAssertEqual(doc.lines[0].startTime, 12.5, accuracy: 0.01)
        XCTAssertEqual(doc.lines[1].startTime, 16.0, accuracy: 0.01)
        XCTAssertEqual(doc.lines[2].startTime, 62.5, accuracy: 0.01)
    }

    func testNeteaseHelpersAndEAPIEncryption() {
        XCTAssertEqual(NeteaseMusicClient.parsePlaylistID(from: "https://music.163.com/#/playlist?id=3778678"), "3778678")
        XCTAssertEqual(NeteaseMusicClient.parsePlaylistID(from: "19723756"), "19723756")
        XCTAssertEqual(NeteaseMusicClient.extractMusicU(from: "os=iOS; MUSIC_U=abcdef1234567890abcdef; __csrf=xyz"), "abcdef1234567890abcdef")

        let hex = NeteaseMusicClient.encryptEAPI(apiPath: "/api/login/qrcode/unikey", payloadJSON: "{\"type\":1}")
        XCTAssertNotNil(hex)
        XCTAssertEqual((hex?.count ?? 0) % 32, 0)
    }

    func testAppleMusicRSSParsingAndSourceMatching() {
        let rssJSON = """
        {"feed":{"results":[{"id":"123","name":"夜曲","artistName":"周杰伦","artworkUrl100":"https://is1-ssl.mzstatic.com/image/thumb/100x100bb.jpg"}]}}
        """.data(using: .utf8)!
        let songs = AppleMusicCatalogClient.parseRSSTopSongs(data: rssJSON)
        XCTAssertEqual(songs.count, 1)
        XCTAssertEqual(songs[0].title, "夜曲")
        XCTAssertEqual(songs[0].artworkURL, "https://is1-ssl.mzstatic.com/image/thumb/600x600bb.jpg")

        let target = MusicTrack(sourceKind: .appleMusic, sourceID: "1", title: "晴天", artists: ["周杰伦"], duration: 269)
        let candidates = [
            MusicTrack(sourceKind: .netease, sourceID: "10", title: "晴天 (Live)", artists: ["翻唱歌手"], duration: 200),
            MusicTrack(sourceKind: .netease, sourceID: "20", title: "晴天", artists: ["周杰伦"], duration: 269)
        ]
        let best = MusicSourceRouter.pickBestMatch(for: target, in: candidates)
        XCTAssertEqual(best?.sourceID, "20")
    }

    func testLegacyPureBlackAppearanceMigratesToFollowApp() throws {
        let legacyJSON = "\"pureBlack\"".data(using: .utf8)!
        let decoded = try JSONDecoder().decode(MusicAppearanceMode.self, from: legacyJSON)
        XCTAssertEqual(decoded, .followApp)
        XCTAssertEqual(MusicCustomizationConfig.default.appearanceMode, .followApp)
    }
}
