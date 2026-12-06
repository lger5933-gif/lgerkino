import XCTest
@testable import Lgerkino

final class CinemaBackupSchemaTests: XCTestCase {
    /// Realistic anonymized sample matching desktop `映胶 · KINO FILM` `data/cinema-store.json`.
    private let desktopSampleJSON = """
    {
      "settings": {
        "theme": "agy",
        "snowEnabled": true,
        "renderProfile": "cinema",
        "videoScaleMode": "fill",
        "autoCropBlackBars": true,
        "defaultSpeed": 1.25,
        "holdSpeed": 2.5,
        "rememberSpeedAcrossEpisodes": true,
        "settingsMigrationVersion": 5,
        "danmu": {
          "enabled": true,
          "fontSize": 22,
          "opacity": 0.85,
          "speed": 1,
          "areaLimit": 0.25,
          "displayPosition": "top",
          "timeOffset": 0,
          "blockWords": ["剧透", "/^广告\\\\d+$/"],
          "servers": [
            {
              "id": "dandan-official",
              "name": "弹弹play 公共接口",
              "url": "https://api.dandanplay.net",
              "enabled": true
            }
          ]
        }
      },
      "subscriptions": [
        {
          "id": "sub-default-catvod",
          "name": "CatVodNode 默认订阅",
          "url": "https://9280.kstore.vip/cat/index.js.md5",
          "type": "catvod",
          "enabled": true,
          "lastMd5": "fcb485c472bd466a1a49c13396a3c1b4",
          "lastUpdatedAt": 1796542943027,
          "siteCount": 2,
          "runtimeUrl": "http://192.168.1.88:19988",
          "configPagePath": "/website"
        }
      ],
      "sitePreferences": {
        "sub-default-catvod::nodejs_wogg": { "hidden": false, "order": 0 },
        "sub-default-catvod::nodejs_gengxin": { "hidden": true, "order": 1 }
      },
      "cachedSites": {
        "sub-default-catvod": [
          {
            "id": "sub-default-catvod::nodejs_wogg",
            "subscriptionId": "sub-default-catvod",
            "subscriptionName": "CatVodNode 默认订阅",
            "subscriptionType": "catvod",
            "key": "nodejs_wogg",
            "name": "玩偶|4K",
            "api": "/spider/wogg/1",
            "searchable": true,
            "filterable": true,
            "quickSearch": true,
            "ext": { "mirror": "https://wogg.example.com", "timeout": 8000 },
            "hidden": false,
            "order": 0,
            "baseUrl": "http://192.168.1.88:19988"
          }
        ]
      },
      "history": [
        {
          "id": "sub-default-catvod::nodejs_wogg::/voddetail/136798.html",
          "siteId": "sub-default-catvod::nodejs_wogg",
          "siteName": "玩偶|4K",
          "vod_id": "/voddetail/136798.html",
          "vod_name": "不洁之夜",
          "vod_pic": "https://example.com/poster.webp",
          "vod_remarks": "更新至HD",
          "routeName": "夸克原画",
          "routeIndex": 0,
          "episodeName": "1080p.mp4",
          "episodeIndex": 0,
          "position": 1109,
          "duration": 5590,
          "speed": 1.25,
          "updatedAt": 1796362364949
        }
      ],
      "favorites": [
        {
          "id": "sub-default-catvod::nodejs_wogg::/voddetail/999.html",
          "siteId": "sub-default-catvod::nodejs_wogg",
          "siteName": "玩偶|4K",
          "vod_id": "/voddetail/999.html",
          "vod_name": "星际穿越",
          "vod_pic": "https://example.com/interstellar.jpg",
          "vod_remarks": "4K HDR",
          "vod_year": "2014",
          "addedAt": 1796362000000
        }
      ],
      "lastSiteId": "sub-default-catvod::nodejs_wogg",
      "recentSiteIds": ["sub-default-catvod::nodejs_wogg"],
      "liveSources": [
        {
          "id": "live-default-iptv-zho",
          "name": "中文公开电视频道",
          "url": "https://iptv-org.github.io/iptv/languages/zho.m3u",
          "origin": "manual",
          "enabled": true,
          "channelCount": 233
        }
      ],
      "liveFavorites": [],
      "livePrefs": { "viewMode": "platforms", "guideOpen": true },
      "angelLiveSources": [
        {
          "id": "angel-src-1",
          "name": "Angel Live custom source",
          "url": "https://plugins.carsonn.works/s/test.json",
          "enabled": true,
          "apiVersion": 1
        }
      ],
      "angelLiveCookies": { "bilibili": "SESSDATA=demo" },
      "searchPrefs": {
        "recentSearches": ["太阳雨"],
        "excludedSiteIds": ["sub-default-catvod::nodejs_gengxin"]
      },
      "windowBounds": { "x": 500, "y": 100, "width": 1392, "height": 888, "isMaximized": false }
    }
    """

    func testLosslessDesktopRoundTripPreservesAllSharedAndDesktopOnlyFields() throws {
        // Prepend UTF-8 BOM to also validate BOM handling
        let bomData = Data([0xEF, 0xBB, 0xBF]) + Data(desktopSampleJSON.utf8)
        let decoded = try CinemaBackupCodec.decode(data: bomData)

        XCTAssertEqual(decoded.subscriptions.count, 1)
        XCTAssertEqual(decoded.subscriptions[0].runtimeUrl, "http://192.168.1.88:19988")
        XCTAssertEqual(decoded.cachedSites["sub-default-catvod"]?.first?.name, "玩偶|4K")
        XCTAssertEqual(decoded.history.count, 1)
        XCTAssertEqual(decoded.history[0].position, 1109, accuracy: 0.01)
        XCTAssertEqual(decoded.favorites.count, 1)
        XCTAssertEqual(decoded.favorites[0].vodName, "星际穿越")
        XCTAssertEqual(decoded.settings?.danmu?.blockWords, ["剧透", "/^广告\\d+$/"])
        XCTAssertEqual(decoded.settings?.extra["theme"], .string("agy"))
        XCTAssertEqual(decoded.windowBounds?["width"], .int(1392))
        XCTAssertEqual(decoded.livePrefs?["guideOpen"], .bool(true))
        XCTAssertEqual(decoded.angelLiveCookies["bilibili"], "SESSDATA=demo")

        // Encode back to JSON and decode again
        let reEncoded = try CinemaBackupCodec.encode(decoded)
        let roundTripped = try CinemaBackupCodec.decode(data: reEncoded)

        XCTAssertEqual(roundTripped.format, "kino-film-backup-v1")
        XCTAssertEqual(roundTripped.settings?.extra["renderProfile"], .string("cinema"))
        XCTAssertEqual(roundTripped.windowBounds?["height"], .int(888))
        XCTAssertEqual(roundTripped.liveSources.first?.channelCount, 233)
        XCTAssertEqual(roundTripped.angelLiveSources.first?.apiVersion, 1)
        XCTAssertEqual(roundTripped.history.first?.vodId, "/voddetail/136798.html")
    }

    func testConflictMergePrefersNewerTimestampsAndDeduplicatesDanmu() throws {
        let local = CinemaStoreDocument(
            settings: DesktopAppSettingsSnapshot(
                danmu: DanmuSettings(
                    enabled: true,
                    fontSize: 20,
                    opacity: 0.85,
                    speed: 1.0,
                    areaLimit: 0.5,
                    displayPosition: .top,
                    timeOffset: 0,
                    blockWords: ["剧透"],
                    servers: [
                        DanmuServerConfig(id: "s1", name: "官方", url: "https://api.dandanplay.net", enabled: true)
                    ]
                )
            ),
            subscriptions: [
                SubscriptionItem(id: "sub1", name: "CatVod", url: "https://x/index.js.md5", type: .catvod, lastUpdatedAt: 1000, runtimeUrl: "http://192.168.1.9:19988")
            ],
            history: [
                WatchHistoryItem(
                    id: "show-a", siteId: "s", siteName: "S", vodId: "a", vodName: "片A", vodPic: "",
                    routeName: "R1", routeIndex: 0, episodeName: "E1", episodeIndex: 0,
                    position: 420, duration: 2400, speed: 1.5, updatedAt: 2000
                ),
                WatchHistoryItem(
                    id: "show-b", siteId: "s", siteName: "S", vodId: "b", vodName: "片B", vodPic: "",
                    routeName: "R1", routeIndex: 0, episodeName: "E2", episodeIndex: 1,
                    position: 100, duration: 2400, speed: 1.0, updatedAt: 1000
                )
            ],
            favorites: [
                FavoriteItem(id: "fav-1", siteId: "s", siteName: "S", vodId: "1", vodName: "收藏1", vodPic: "", addedAt: 1000)
            ],
            showMemories: [
                "show-a": ShowPlaybackMemory(showId: "show-a", preferredSpeed: 1.5, introSkipSeconds: 90, outroSkipSeconds: 60, updatedAt: 3000)
            ]
        )

        let incoming = CinemaStoreDocument(
            settings: DesktopAppSettingsSnapshot(
                danmu: DanmuSettings(
                    enabled: true,
                    fontSize: 22,
                    opacity: 0.85,
                    speed: 1.0,
                    areaLimit: 0.5,
                    displayPosition: .top,
                    timeOffset: 0,
                    blockWords: ["剧透", "刷屏"],
                    servers: [
                        DanmuServerConfig(id: "s1", name: "官方", url: "https://api.dandanplay.net/", enabled: true),
                        DanmuServerConfig(id: "s2", name: "自建", url: "https://danmu.local", enabled: true)
                    ]
                )
            ),
            subscriptions: [
                SubscriptionItem(id: "sub1", name: "CatVod 更新", url: "https://x/index.js.md5", type: .catvod, lastUpdatedAt: 2000, runtimeUrl: nil)
            ],
            history: [
                WatchHistoryItem(
                    id: "show-a", siteId: "s", siteName: "S", vodId: "a", vodName: "片A", vodPic: "",
                    routeName: "R1", routeIndex: 0, episodeName: "E1", episodeIndex: 0,
                    position: 120, duration: 2400, speed: 1.0, updatedAt: 1500
                ),
                WatchHistoryItem(
                    id: "show-b", siteId: "s", siteName: "S", vodId: "b", vodName: "片B", vodPic: "",
                    routeName: "R1", routeIndex: 0, episodeName: "E3", episodeIndex: 2,
                    position: 900, duration: 2400, speed: 1.25, updatedAt: 5000
                )
            ],
            favorites: [
                FavoriteItem(id: "fav-2", siteId: "s", siteName: "S", vodId: "2", vodName: "收藏2", vodPic: "", addedAt: 4000)
            ],
            showMemories: [
                "show-a": ShowPlaybackMemory(showId: "show-a", preferredSpeed: 1.0, introSkipSeconds: 30, outroSkipSeconds: 0, updatedAt: 1000)
            ]
        )

        let merged = CinemaBackupCodec.merge(local: local, incoming: incoming, preferIncomingScalarSettings: false)

        // Newer history wins per showId, sorted descending by updatedAt
        XCTAssertEqual(merged.history.count, 2)
        XCTAssertEqual(merged.history[0].id, "show-b")
        XCTAssertEqual(merged.history[0].position, 900, accuracy: 0.01)
        XCTAssertEqual(merged.history[1].id, "show-a")
        XCTAssertEqual(merged.history[1].position, 420, accuracy: 0.01)

        // Favorites union
        XCTAssertEqual(merged.favorites.count, 2)
        XCTAssertEqual(merged.favorites[0].id, "fav-2")

        // Local runtimeUrl preserved even when remote subscription had newer timestamp with nil runtimeUrl
        XCTAssertEqual(merged.subscriptions.first?.name, "CatVod 更新")
        XCTAssertEqual(merged.subscriptions.first?.runtimeUrl, "http://192.168.1.9:19988")

        // Newer show memory preserved
        XCTAssertEqual(merged.showMemories["show-a"]?.introSkipSeconds, 90)
        XCTAssertEqual(merged.showMemories["show-a"]?.preferredSpeed, 1.5)

        // Danmu servers & blockWords deduplicated union
        XCTAssertEqual(merged.settings?.danmu?.servers.count, 2)
        XCTAssertEqual(merged.settings?.danmu?.blockWords, ["剧透", "刷屏"])
    }
}
