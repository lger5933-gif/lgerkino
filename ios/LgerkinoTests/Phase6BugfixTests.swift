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
}
