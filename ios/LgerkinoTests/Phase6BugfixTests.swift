import XCTest
@testable import Lgerkino

final class Phase6BugfixTests: XCTestCase {
    // MARK: - CatVod half-typed LAN address

    func testMalformedIPv4HostsAreTreatedAsInvalid() {
        XCTAssertTrue(LocalStore.isLoopbackAddress("http://192.168.1."))
        XCTAssertTrue(LocalStore.isLoopbackAddress("192.168.1"))
        XCTAssertTrue(LocalStore.isLoopbackAddress("http://192.168.1.300:19988"))
        XCTAssertTrue(LocalStore.isLoopbackAddress("http://127.0.0.1:19988"))
        XCTAssertFalse(LocalStore.isLoopbackAddress("http://192.168.1.6:19988"))
        XCTAssertFalse(LocalStore.isLoopbackAddress("https://catvod.example.com"))
    }

    // MARK: - Nutstore WebDAV root folder resolution

    func testNutstoreRootDetection() {
        XCTAssertTrue(WebDAVSyncService.isNutstoreRoot(serverURL: "https://dav.jianguoyun.com/dav/"))
        XCTAssertTrue(WebDAVSyncService.isNutstoreRoot(serverURL: "https://dav.jianguoyun.com/dav"))
        XCTAssertFalse(WebDAVSyncService.isNutstoreRoot(serverURL: "https://dav.jianguoyun.com/dav/我的坚果云/"))
        XCTAssertFalse(WebDAVSyncService.isNutstoreRoot(serverURL: "https://example.com/dav/"))
    }

    func testParseCollectionNamesFromMultistatus() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response><D:href>/dav/</D:href></D:response>
          <D:response><D:href>/dav/%E6%88%91%E7%9A%84%E5%9D%9A%E6%9E%9C%E4%BA%91/</D:href></D:response>
          <D:response><D:href>/dav/Other/</D:href></D:response>
          <D:response><D:href>/dav/readme.txt</D:href></D:response>
        </D:multistatus>
        """
        let names = WebDAVSyncService.parseCollectionNames(from: Data(xml.utf8), basePath: "/dav/")
        XCTAssertEqual(names, ["我的坚果云", "Other"])
    }

    func testChooseRootFolderPrefersMyNutstore() {
        XCTAssertEqual(
            WebDAVSyncService.chooseRootFolder(remotePath: "/Lgerkino/cinema-store.json", collections: ["Other", "我的坚果云"]),
            "我的坚果云"
        )
        XCTAssertNil(
            WebDAVSyncService.chooseRootFolder(remotePath: "/我的坚果云/Lgerkino/cinema-store.json", collections: ["我的坚果云"])
        )
        XCTAssertEqual(
            WebDAVSyncService.chooseRootFolder(remotePath: "/Lgerkino/cinema-store.json", collections: ["Docs"]),
            "Docs"
        )
        XCTAssertNil(WebDAVSyncService.chooseRootFolder(remotePath: "/Lgerkino/cinema-store.json", collections: []))
    }

    // MARK: - Danmu scheduler overtaking

    func testFastBulletCannotOvertakeSlowBulletInSameLane() {
        let scheduler = DanmuTrackScheduler(minHorizontalGap: 30)
        // Slow bullet still has its tail 300px inside the screen; a much faster newcomer would catch it.
        let slots = [DanmuTrackSlot(trailingRightEdge: 300, speedPxPerSec: 60)]
        XCTAssertNil(scheduler.findAvailableScrollLane(slots: slots, canvasWidth: 800, newBulletWidth: 120, newSpeedPxPerSec: 260))
        // A newcomer with the same speed never closes the gap.
        XCTAssertEqual(scheduler.findAvailableScrollLane(slots: slots, canvasWidth: 800, newBulletWidth: 120, newSpeedPxPerSec: 60), 0)
    }

    // MARK: - Cloud-drive / CatVod / CatPawOpen / T4 Play URL Normalization

    private func makeCatVodSite(baseUrl: String = "http://192.168.1.100:19988") -> SiteConfig {
        SiteConfig(
            id: "sub-cat::huban",
            subscriptionId: "sub-cat",
            subscriptionName: "NAS CatVod",
            subscriptionType: .catvod,
            key: "huban",
            name: "虎斑|4K",
            api: "/spider/huban/3",
            searchable: true,
            filterable: true,
            quickSearch: true,
            ext: nil,
            hidden: false,
            order: 0,
            baseUrl: baseUrl,
            apiType: 3
        )
    }

    func testPlayableURLHandlesUnescapedBracketsAndChineseCharacters() {
        let raw = "https://dl-pc.quark.cn/file/[4.3GB]两京十五日 01.mkv?name=两京十五日&encoded=%E4%B8%A4"
        let url = TVBoxClient.playableURL(from: raw)
        XCTAssertNotNil(url)
        XCTAssertTrue(url?.absoluteString.contains("%5B4.3GB%5D") == true)
        XCTAssertTrue(url?.absoluteString.contains("%E4%B8%A4") == true)
        XCTAssertFalse(url?.absoluteString.contains("%25E4") == true)
    }

    func testParsePlayURLRewritesLoopbackAndRelativeProxyURLs() {
        let site = makeCatVodSite(baseUrl: "http://192.168.1.100:19988")

        // 1. Remote CatVod loopback proxy rewritten to LAN IP
        let loopbackRes = TVBoxClient.parsePlayURLResponse(
            json: [
                "url": ["原画", "http://127.0.0.1:19988/proxy/quark/[4.3GB]两京十五日.mkv"],
                "header": ["User-Agent": "Quark", "Cookie": "k=v", "X-Num": 42]
            ],
            fallbackURL: "token123",
            site: site
        )
        XCTAssertTrue(loopbackRes.url.hasPrefix("http://192.168.1.100:19988/proxy/quark/"))
        XCTAssertNotNil(TVBoxClient.playableURL(from: loopbackRes.url, site: site))
        XCTAssertEqual(loopbackRes.headers?["Cookie"], "k=v")
        XCTAssertEqual(loopbackRes.headers?["X-Num"], "42")

        // 2. On-device CatPawOpen (`apiType == 14`) preserves local 127.0.0.1 worker URL
        var embeddedSite = site
        embeddedSite.apiType = 14
        embeddedSite.baseUrl = "https://example.com/index.js.md5"
        let embeddedRes = TVBoxClient.parsePlayURLResponse(
            json: ["url": ["原画", "http://127.0.0.1:45678/proxy/quark/[4.3GB]01.mkv"]],
            fallbackURL: "token123",
            site: embeddedSite
        )
        XCTAssertTrue(embeddedRes.url.hasPrefix("http://127.0.0.1:45678/proxy/quark/"))

        // 3. Relative `/proxy/...` path for remote CatVod
        let relativeRes = TVBoxClient.parsePlayURLResponse(
            json: ["url": ["夸克原画", "/proxy/quark/stream?id=1"]],
            fallbackURL: "token123",
            site: site
        )
        XCTAssertEqual(relativeRes.url, "http://192.168.1.100:19988/proxy/quark/stream?id=1")

        // 4. `proxy://...` URI
        let proxySchemeRes = TVBoxClient.parsePlayURLResponse(
            json: ["url": "proxy://do=quark&id=abc"],
            fallbackURL: "token123",
            site: site
        )
        XCTAssertEqual(proxySchemeRes.url, "http://192.168.1.100:19988/proxy?do=quark&id=abc")

        // 5. Nested `data` wrapper + `label$url` format
        let nestedRes = TVBoxClient.parsePlayURLResponse(
            json: ["code": 0, "data": ["url": "原画$https://cdn.example.com/v.m3u8#超清$https://cdn.example.com/v2.m3u8"]],
            fallbackURL: "token123",
            site: site
        )
        XCTAssertEqual(nestedRes.url, "https://cdn.example.com/v.m3u8")

        // 6. Array of objects `[{"name": ..., "url": ...}]`
        let objectArrayRes = TVBoxClient.parsePlayURLResponse(
            json: ["url": [["name": "原画", "url": "https://cdn.example.com/4k.mp4"]]],
            fallbackURL: "token123",
            site: site
        )
        XCTAssertEqual(objectArrayRes.url, "https://cdn.example.com/4k.mp4")
    }

    @MainActor
    func testSelectSubscriptionEnablesAndActivatesSite() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lgerkino-subswitch-\(UUID().uuidString)", isDirectory: true)
        let store = LocalStore(storageDirectory: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let sub1 = SubscriptionItem(id: "sub-1", name: "配置A", url: "https://a.example/tv.json", type: .tvbox, enabled: true)
        let sub2 = SubscriptionItem(id: "sub-2", name: "配置B", url: "https://b.example/tv.json", type: .tvbox, enabled: false)
        store.upsertSubscription(sub1)
        store.upsertSubscription(sub2)

        let siteA = SiteConfig(
            id: "sub-1::huban",
            subscriptionId: "sub-1",
            subscriptionName: "配置A",
            subscriptionType: .tvbox,
            key: "huban",
            name: "虎斑|4K",
            api: "https://a.example/huban",
            searchable: true,
            filterable: true,
            quickSearch: true,
            ext: nil,
            hidden: false,
            order: 0,
            baseUrl: nil,
            apiType: 4
        )
        let siteB = SiteConfig(
            id: "sub-2::wogg",
            subscriptionId: "sub-2",
            subscriptionName: "配置B",
            subscriptionType: .tvbox,
            key: "wogg",
            name: "玩偶4K",
            api: "https://b.example/wogg",
            searchable: true,
            filterable: true,
            quickSearch: true,
            ext: nil,
            hidden: false,
            order: 0,
            baseUrl: nil,
            apiType: 4
        )
        store.setCachedSites(for: "sub-1", sites: [siteA])
        store.setCachedSites(for: "sub-2", sites: [siteB])

        let container = AppContainer(store: store)
        XCTAssertEqual(container.activeSite?.id, "sub-1::huban")

        let switched = container.selectSubscription("sub-2")
        XCTAssertEqual(switched?.id, "sub-2::wogg")
        XCTAssertEqual(container.activeSite?.id, "sub-2::wogg")
        XCTAssertTrue(store.subscriptions.first(where: { $0.id == "sub-2" })?.enabled == true)
    }
}
