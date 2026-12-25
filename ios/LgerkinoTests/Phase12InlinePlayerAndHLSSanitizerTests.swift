import XCTest
@testable import Lgerkino

final class Phase12InlinePlayerAndHLSSanitizerTests: XCTestCase {

    func testHLSSanitizerStripsDiscontinuityAdBlockAndKeepsMainContent() {
        let playlist = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:6
        #EXTINF:5.0,
        https://cdn.main.example/video/seg001.ts
        #EXTINF:5.0,
        https://cdn.main.example/video/seg002.ts
        #EXTINF:5.0,
        https://cdn.main.example/video/seg003.ts
        #EXTINF:5.0,
        https://cdn.main.example/video/seg004.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:4.0,
        https://ads.sponsor.net/promo/ad_001.ts
        #EXTINF:4.0,
        https://ads.sponsor.net/promo/ad_002.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:5.0,
        https://cdn.main.example/video/seg005.ts
        #EXTINF:5.0,
        https://cdn.main.example/video/seg006.ts
        #EXT-X-ENDLIST
        """

        let result = HLSM3U8Sanitizer.sanitize(playlist: playlist)
        XCTAssertEqual(result.removedDiscontinuityBlocks, 1)
        XCTAssertEqual(result.removedSegmentCount, 2)
        XCTAssertEqual(result.totalOriginalSegments, 8)
        XCTAssertFalse(result.sanitizedPlaylist.contains("ads.sponsor.net"))
        XCTAssertTrue(result.sanitizedPlaylist.contains("seg001.ts"))
        XCTAssertTrue(result.sanitizedPlaylist.contains("seg006.ts"))
    }

    func testHLSSanitizerPreservesMasterPlaylistAndResolvesRelativeURLs() {
        let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=4500000,RESOLUTION=1920x1080
        1080p/index.m3u8
        """
        let base = URL(string: "https://cdn.example.com/hls/master.m3u8")!
        let result = HLSM3U8Sanitizer.sanitize(playlist: master, baseURL: base)
        XCTAssertEqual(result.removedSegmentCount, 0)
        XCTAssertTrue(result.sanitizedPlaylist.contains("https://cdn.example.com/hls/1080p/index.m3u8"))
    }

    func testPlaybackDropRecoveryPlannerSelectsUntriedAlternativesAndCapsAttempts() {
        var planner = PlaybackDropRecoveryPlanner(initialSiteId: "site-a", maxAttempts: 2)
        let alts = [
            VodItem(siteId: "site-a", siteName: "A", vodId: "1", vodName: "Test", vodPic: ""),
            VodItem(siteId: "site-b", siteName: "B", vodId: "2", vodName: "Test", vodPic: ""),
            VodItem(siteId: "site-c", siteName: "C", vodId: "3", vodName: "Test", vodPic: ""),
            VodItem(siteId: "site-d", siteName: "D", vodId: "4", vodName: "Test", vodPic: "")
        ]

        let first = planner.nextCandidate(from: alts)
        XCTAssertEqual(first?.siteId, "site-b")
        let second = planner.nextCandidate(from: alts)
        XCTAssertEqual(second?.siteId, "site-c")
        let third = planner.nextCandidate(from: alts)
        XCTAssertNil(third)
    }

    func testExternalSubtitleParserHandlesSRTAndASSAndLookup() {
        let srt = """
        1
        00:00:01,500 --> 00:00:04,000
        <i>Hello</i> World

        2
        00:00:05,000 --> 00:00:08,250
        第二行字幕
        """
        let cues = ExternalSubtitleParser.parse(srt)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].text, "Hello World")
        XCTAssertEqual(ExternalSubtitleParser.activeText(in: cues, at: 2.0), "Hello World")
        XCTAssertNil(ExternalSubtitleParser.activeText(in: cues, at: 4.5))
        XCTAssertEqual(ExternalSubtitleParser.activeText(in: cues, at: 6.0), "第二行字幕")

        let ass = """
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:10.00,0:00:13.50,Default,,0,0,0,,{\\an8\\fs22}第一行\\N第二行
        """
        let assCues = ExternalSubtitleParser.parse(ass)
        XCTAssertEqual(assCues.count, 1)
        XCTAssertEqual(assCues[0].text, "第一行\n第二行")
        XCTAssertEqual(ExternalSubtitleParser.activeText(in: assCues, at: 11.0), "第一行\n第二行")
    }

    func testBilibiliCommunityParserDecodesCreatorAndComments() {
        let creatorJSON = """
        {
          "code": 0,
          "data": {
            "card": {
              "mid": "123456",
              "name": "清河半醒",
              "face": "//i0.hdslb.com/face.jpg",
              "sign": "户外探钓",
              "fans": 105000,
              "live_room": { "liveStatus": 1, "roomid": 9988, "title": "夜钓直播" }
            },
            "archive_count": 180,
            "following": true
          }
        }
        """
        let card = BilibiliCommunityParser.parseCreatorCard(from: Data(creatorJSON.utf8), fallbackMid: 123456)
        XCTAssertEqual(card?.name, "清河半醒")
        XCTAssertEqual(card?.fansCount, 105000)
        XCTAssertEqual(card?.formattedFans, "10.5万")
        XCTAssertEqual(card?.archiveCount, 180)
        XCTAssertEqual(card?.isFollowing, true)
        XCTAssertEqual(card?.isLive, true)
        XCTAssertEqual(card?.liveRoomId, 9988)

        let commentsJSON = """
        {
          "code": 0,
          "data": {
            "cursor": { "all_count": 720, "next": 2, "is_end": false },
            "replies": [
              {
                "rpid": 1001,
                "like": 420,
                "ctime": 1730000000,
                "rcount": 2,
                "member": { "mid": "88", "uname": "热评用户", "avatar": "//i0.hdslb.com/a.jpg" },
                "content": { "message": "这一期太顶了！" },
                "replies": [
                  {
                    "rpid": 1002,
                    "like": 12,
                    "ctime": 1730000100,
                    "rcount": 0,
                    "member": { "mid": "99", "uname": "楼中楼", "avatar": "" },
                    "content": { "message": "确实！" }
                  }
                ]
              }
            ]
          }
        }
        """
        let page = BilibiliCommunityParser.parseCommentsPage(from: Data(commentsJSON.utf8))
        XCTAssertEqual(page.totalCount, 720)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].authorName, "热评用户")
        XCTAssertEqual(page.items[0].subReplies.count, 1)
        XCTAssertEqual(page.items[0].subReplies[0].content, "确实！")
    }

    func testHLSSanitizerRewritesKeyMapAndMasterVariantPlaylists() {
        let baseURL = URL(string: "https://cdn.example.com/live/show/master.m3u8")!
        let master = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac",NAME="Chinese",URI="audio/zh.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=4800000,RESOLUTION=1920x1080
        1080p/index.m3u8
        """
        var rewrittenChildren: [URL] = []
        let masterRes = HLSM3U8Sanitizer.sanitize(playlist: master, baseURL: baseURL) { childURL in
            rewrittenChildren.append(childURL)
            return "http://127.0.0.1:50000/hls/child_\(rewrittenChildren.count).m3u8"
        }
        XCTAssertEqual(rewrittenChildren.count, 2)
        XCTAssertTrue(masterRes.sanitizedPlaylist.contains("URI=\"http://127.0.0.1:50000/hls/child_1.m3u8\""))
        XCTAssertTrue(masterRes.sanitizedPlaylist.contains("http://127.0.0.1:50000/hls/child_2.m3u8"))

        let encryptedMedia = """
        #EXTM3U
        #EXT-X-VERSION:6
        #EXT-X-MAP:URI="init.mp4"
        #EXT-X-KEY:METHOD=AES-128,URI="keys/enc.key"
        #EXTINF:6.0,
        seg001.m4s
        #EXT-X-ENDLIST
        """
        let mediaRes = HLSM3U8Sanitizer.sanitize(playlist: encryptedMedia, baseURL: URL(string: "https://cdn.example.com/vod/ep1/index.m3u8")!)
        XCTAssertTrue(mediaRes.sanitizedPlaylist.contains("URI=\"https://cdn.example.com/vod/ep1/init.mp4\""))
        XCTAssertTrue(mediaRes.sanitizedPlaylist.contains("URI=\"https://cdn.example.com/vod/ep1/keys/enc.key\""))
        XCTAssertTrue(mediaRes.sanitizedPlaylist.contains("https://cdn.example.com/vod/ep1/seg001.m4s"))
    }
}
