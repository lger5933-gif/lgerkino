import XCTest
@testable import Lgerkino

final class Phase2VodAndSyncTests: XCTestCase {
    // MARK: - Multi-Route Episode Parser & Safe JSON Comment Stripping

    func testVodRouteParserHandlesMultipleRoutesAndFallbacks() {
        let from = "夸克原画$$$M3U8高速"
        let url = "第01集$https://a.com/1.m3u8#第02集$https://a.com/2.m3u8$$$https://b.com/movie.mp4"

        let routes = VodRouteParser.parse(playFrom: from, playUrl: url)
        XCTAssertEqual(routes.count, 2)
        XCTAssertEqual(routes[0].name, "夸克原画")
        XCTAssertEqual(routes[0].episodes.count, 2)
        XCTAssertEqual(routes[0].episodes[0].name, "第01集")
        XCTAssertEqual(routes[0].episodes[1].url, "https://a.com/2.m3u8")

        XCTAssertEqual(routes[1].name, "M3U8高速")
        XCTAssertEqual(routes[1].episodes.count, 1)
        XCTAssertEqual(routes[1].episodes[0].name, "第 1 集")
        XCTAssertEqual(routes[1].episodes[0].url, "https://b.com/movie.mp4")
    }

    func testStripJSONCommentsPreservesURLsInsideStrings() throws {
        let commented = """
        // Top comment
        {
          /* Block comment */
          "sites": [
            { "key": "s1", "name": "测试站", "type": 1, "api": "https://api.example.com/provide/vod/" } // trailing comment
          ]
        }
        """
        let stripped = VodRouteParser.stripJSONComments(commented)
        let data = try XCTUnwrap(stripped.data(using: .utf8))
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let sites = try XCTUnwrap(obj["sites"] as? [[String: Any]])
        XCTAssertEqual(sites.first?["api"] as? String, "https://api.example.com/provide/vod/")
    }

    // MARK: - TVBox Subscription Config Parser (Sites + Lives + Angel Live Guard)

    func testTVBoxSubscriptionParsingExtractsSitesAndLegacyBase64Lives() throws {
        let base64LiveURL = Data("https://live.example.com/tv.m3u".utf8).base64EncodedString()
        let raw = """
        {
          "sites": [
            { "key": "cms1", "name": "极速JSON", "type": 1, "api": "https://cms.example.com/api.php/provide/vod/", "searchable": 1 },
            { "key": "t4site", "name": "云端T4", "type": 4, "api": "https://t4.example.com/vod", "searchable": 1 },
            { "key": "jar_only", "name": "纯JAR不可直连", "type": 3, "api": "csp_Demo" }
          ],
          "lives": [
            { "name": "高清频道", "url": "https://iptv.example.com/hd.m3u", "epg": "https://epg.example.com/e.xml" },
            { "group": "redirect", "channels": [{ "name": "备用直播", "urls": ["proxy://do=live&type=txt&ext=\(base64LiveURL)"] }] }
          ]
        }
        """
        let sub = SubscriptionItem(id: "sub-tv", name: "我的TVBox", url: "https://cfg.example.com/tv.json", type: .tvbox)
        let parsed = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: raw, subscription: sub)

        XCTAssertEqual(parsed.sites.count, 2)
        XCTAssertEqual(parsed.sites[0].id, "sub-tv::cms1")
        XCTAssertEqual(parsed.sites[1].apiType, 4)
        XCTAssertEqual(parsed.liveSources.count, 2)
        XCTAssertEqual(parsed.liveSources[0].epgUrl, "https://epg.example.com/e.xml")
        XCTAssertEqual(parsed.liveSources[1].url, "https://live.example.com/tv.m3u")
        XCTAssertNil(parsed.warning)
    }

    func testTVBoxParserDetectsAngelLiveManifestAndWarns() throws {
        let raw = """
        {
          "plugins": [
            { "pluginId": "huya", "zipURL": "https://plugins.example.com/huya.zip" }
          ]
        }
        """
        let sub = SubscriptionItem(id: "sub-wrong", name: "误填直播源", url: "https://x/m.json", type: .tvbox)
        let parsed = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: raw, subscription: sub)

        XCTAssertTrue(parsed.sites.isEmpty)
        XCTAssertNotNil(parsed.warning)
        XCTAssertTrue(parsed.warning?.contains("Angel Live") == true)
    }

    // MARK: - MacCMS XML Feed Parser

    func testMacCMSXMLParserExtractsCategoriesVideosAndRoutes() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="5.1">
          <class>
            <ty id="1">电影</ty>
            <ty id="2">剧集</ty>
          </class>
          <list page="1" pagecount="12" recordcount="240">
            <video>
              <id>888</id>
              <name><![CDATA[银翼杀手 2049]]></name>
              <pic>https://img.example.com/br2049.jpg</pic>
              <note>4K HDR</note>
              <year>2017</year>
              <area>美国</area>
              <dl>
                <dd flag="m3u8"><![CDATA[正片$https://cdn.example.com/2049.m3u8]]></dd>
              </dl>
            </video>
          </list>
        </rss>
        """
        let feed = try XCTUnwrap(MacCMSXMLParser.parse(data: Data(xml.utf8)))
        XCTAssertEqual(feed.categories.count, 2)
        XCTAssertEqual(feed.categories[0].typeName, "电影")
        XCTAssertEqual(feed.pagecount, 12)
        XCTAssertEqual(feed.total, 240)
        XCTAssertEqual(feed.videos.count, 1)
        XCTAssertEqual(feed.videos[0].vodName, "银翼杀手 2049")
        XCTAssertEqual(feed.videos[0].playFromParts, ["m3u8"])

        let routes = VodRouteParser.parse(
            playFrom: feed.videos[0].playFromParts.joined(separator: "$$$"),
            playUrl: feed.videos[0].playUrlParts.joined(separator: "$$$")
        )
        XCTAssertEqual(routes.first?.episodes.first?.url, "https://cdn.example.com/2049.m3u8")
    }

    // MARK: - WebDAV Helpers & LocalStore Persistence / Recovery

    func testWebDAVURLAndBasicAuthConstruction() throws {
        let url = try WebDAVSyncService.buildRemoteFileURL(
            serverURL: "https://dav.jianguoyun.com/dav/",
            remotePath: "/Lgerkino/cinema-store.json"
        )
        XCTAssertEqual(url.absoluteString, "https://dav.jianguoyun.com/dav/Lgerkino/cinema-store.json")

        let header = WebDAVSyncService.makeBasicAuthHeader(username: "kino@test.com", password: "secret")
        XCTAssertEqual(header, "Basic " + Data("kino@test.com:secret".utf8).base64EncodedString())
    }

    @MainActor
    func testLocalStorePersistsAndRecoversFromBackupFile() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LocalStore(storageDirectory: tempDir)
        let vod = VodItem(siteId: "s1", siteName: "站点1", vodId: "v1", vodName: "沙丘 2", vodPic: "https://x/p.jpg")
        XCTAssertTrue(store.toggleFavorite(from: vod))
        store.updateShowMemory(ShowPlaybackMemory(showId: vod.id, preferredSpeed: 1.5, introSkipSeconds: 75, outroSkipSeconds: 45))
        store.persist(immediate: true)

        // Second write creates `.bak` snapshot; then corrupt primary file to test automatic `.bak` recovery
        store.upsertHistory(
            WatchHistoryItem(
                id: vod.id, siteId: "s1", siteName: "站点1", vodId: "v1", vodName: "沙丘 2", vodPic: "",
                routeName: "蓝光", routeIndex: 0, episodeName: "正片", episodeIndex: 0,
                position: 333, duration: 9900, speed: 1.5, updatedAt: 1796543000000
            ),
            immediate: true
        )

        let primaryURL = tempDir.appendingPathComponent("cinema-store.json")
        try Data("corrupt-json-payload".utf8).write(to: primaryURL, options: .atomic)

        let recoveredStore = LocalStore(storageDirectory: tempDir)
        XCTAssertTrue(recoveredStore.isFavorited(showId: vod.id))
        XCTAssertEqual(recoveredStore.showMemory(for: vod.id).introSkipSeconds, 75)
    }
}
