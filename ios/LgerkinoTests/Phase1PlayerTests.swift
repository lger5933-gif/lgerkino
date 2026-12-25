import XCTest
@testable import Lgerkino
#if canImport(KSPlayer)
import KSPlayer
#endif

final class Phase1PlayerTests: XCTestCase {
    // MARK: - Time Formatting

    func testPlayerTimeFormatterFormatsMinutesHoursAndDeltas() {
        XCTAssertEqual(PlayerTimeFormatter.format(0), "00:00")
        XCTAssertEqual(PlayerTimeFormatter.format(65), "01:05")
        XCTAssertEqual(PlayerTimeFormatter.format(3661), "1:01:01")
        XCTAssertEqual(PlayerTimeFormatter.format(-10), "00:00")
        XCTAssertEqual(PlayerTimeFormatter.formatSignedDelta(34), "+00:34")
        XCTAssertEqual(PlayerTimeFormatter.formatSignedDelta(-125), "-02:05")
    }

    // MARK: - Danmu Parser & Block Rules

    func testDandanplayCommentParsingAndSorting() throws {
        let json = """
        {
          "comments": [
            { "cid": 2, "p": "45.5,5,15051100,u2", "m": "顶部暖琥珀" },
            { "cid": 1, "p": "12.0,1,16777215,u1", "m": "普通滚动弹幕" },
            { "cid": 3, "p": "20.2,4,255,u3", "m": "底部蓝色" },
            { "cid": 4, "p": "25.0,1,16777215,u4", "m": "   " }
          ]
        }
        """.data(using: .utf8)!

        let items = try DanmuParser.parseDandanplayComments(data: json)
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].time, 12.0, accuracy: 0.001)
        XCTAssertEqual(items[0].type, .scroll)
        XCTAssertEqual(items[0].color, "#FFFFFF")

        XCTAssertEqual(items[1].time, 20.2, accuracy: 0.001)
        XCTAssertEqual(items[1].type, .bottom)
        XCTAssertEqual(items[1].color, "#0000FF")

        XCTAssertEqual(items[2].time, 45.5, accuracy: 0.001)
        XCTAssertEqual(items[2].type, .top)
        XCTAssertEqual(items[2].color, "#E5A95C")
    }

    func testDanmuBlockWordsSupportsPlainAndRegex() {
        let rules = ["剧透", "/^刷屏\\d+$/"]
        XCTAssertTrue(DanmuParser.isBlocked("这里有剧透预警", blockWords: rules))
        XCTAssertTrue(DanmuParser.isBlocked("刷屏666", blockWords: rules))
        XCTAssertFalse(DanmuParser.isBlocked("正常弹幕", blockWords: rules))
        XCTAssertFalse(DanmuParser.isBlocked("刷屏abc", blockWords: rules))
    }

    // MARK: - Anti-Overlap Danmu Kinematics Scheduler

    func testDanmuScrollLaneSchedulerPreventsCollisionAndCatchUp() {
        let scheduler = DanmuTrackScheduler(minHorizontalGap: 30)
        // Lane 0 is occupied at right edge; Lane 1 has a slow bullet that a fast bullet would catch; Lane 2 is free.
        let slots = [
            DanmuTrackSlot(trailingRightEdge: 790, speedPxPerSec: 120),
            DanmuTrackSlot(trailingRightEdge: 650, speedPxPerSec: 80),
            DanmuTrackSlot(trailingRightEdge: 120, speedPxPerSec: 120)
        ]

        let lane = scheduler.findAvailableScrollLane(
            slots: slots,
            canvasWidth: 800,
            newBulletWidth: 160,
            newSpeedPxPerSec: 200
        )
        XCTAssertEqual(lane, 2)
    }

    func testDanmuVerticalRegionCalculatesBounds() {
        let topHalf = DanmuTrackScheduler.verticalRegion(canvasHeight: 400, areaLimit: 0.5, position: .top)
        XCTAssertEqual(topHalf.minY, 8, accuracy: 0.01)
        XCTAssertEqual(topHalf.maxY, 208, accuracy: 0.01)

        let bottomQuarter = DanmuTrackScheduler.verticalRegion(canvasHeight: 400, areaLimit: 0.25, position: .bottom)
        XCTAssertEqual(bottomQuarter.maxY, 392, accuracy: 0.01)
        XCTAssertEqual(bottomQuarter.minY, 292, accuracy: 0.01)
    }

    func testDanmuSettingsDecodesLegacyJSONWithProDefaultsAndFiltersBulletTypes() throws {
        // Legacy desktop JSON without the newer pro fields should decode cleanly with sensible defaults
        let legacyJSON = """
        {
          "enabled": true,
          "fontSize": 22,
          "opacity": 0.75,
          "speed": 1.2,
          "areaLimit": 0.5,
          "displayPosition": "top",
          "timeOffset": -1.5,
          "blockWords": ["剧透"],
          "servers": []
        }
        """
        let decoded = try JSONDecoder().decode(DanmuSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.fontSize, 22)
        XCTAssertEqual(decoded.opacity, 0.75, accuracy: 0.001)
        XCTAssertEqual(decoded.lineSpacing, 8, accuracy: 0.001)
        XCTAssertEqual(decoded.density, 0.85, accuracy: 0.001)
        XCTAssertEqual(decoded.strokeWidth, 1.5, accuracy: 0.001)
        XCTAssertTrue(decoded.fontWeightBold)
        XCTAssertTrue(decoded.allowScroll)
        XCTAssertTrue(decoded.allowTop)
        XCTAssertTrue(decoded.allowBottom)
        XCTAssertTrue(decoded.allowColorful)
        XCTAssertTrue(decoded.antiOverlap)

        var custom = decoded
        custom.allowTop = false
        custom.allowBottom = false
        custom.density = 0.55
        custom.strokeWidth = 2.4
        let encoded = try JSONEncoder().encode(custom)
        let roundTrip = try JSONDecoder().decode(DanmuSettings.self, from: encoded)
        XCTAssertFalse(roundTrip.allowTop)
        XCTAssertFalse(roundTrip.allowBottom)
        XCTAssertEqual(roundTrip.density, 0.55, accuracy: 0.001)
        XCTAssertEqual(roundTrip.strokeWidth, 2.4, accuracy: 0.001)
    }

    @MainActor
    func testDanmuEngineAllowsBulletTypeRespectsSettings() {
        let engine = DanmuEngine()
        engine.settings.allowScroll = true
        engine.settings.allowTop = false
        engine.settings.allowBottom = true

        XCTAssertTrue(engine.allowsBulletType(.scroll))
        XCTAssertFalse(engine.allowsBulletType(.top))
        XCTAssertTrue(engine.allowsBulletType(.bottom))
    }

    // MARK: - DLNA SSDP & UPnP XML Helpers

    func testDLNASSDPLocationExtraction() {
        let packet = """
        HTTP/1.1 200 OK\r
        CACHE-CONTROL: max-age=1800\r
        LOCATION: http://192.168.1.88:49152/description.xml\r
        ST: urn:schemas-upnp-org:service:AVTransport:1\r
        \r
        """
        let url = DLNAProtocolHelper.parseSSDPLocation(from: packet)
        XCTAssertEqual(url?.absoluteString, "http://192.168.1.88:49152/description.xml")
    }

    func testDLNAUPnPDescriptionXMLParsing() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <root xmlns="urn:schemas-upnp-org:device-1-0">
          <device>
            <friendlyName>客厅 Sony OLED 电视</friendlyName>
            <manufacturer>Sony Corporation</manufacturer>
            <UDN>uuid:1234-5678</UDN>
            <serviceList>
              <service>
                <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
                <controlURL>/upnp/control/AVTransport1</controlURL>
              </service>
              <service>
                <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
                <controlURL>/upnp/control/RenderingControl1</controlURL>
              </service>
            </serviceList>
          </device>
        </root>
        """.data(using: .utf8)!

        let loc = URL(string: "http://192.168.1.88:49152/desc/root.xml")!
        let device = DLNAProtocolHelper.parseDeviceDescription(xmlData: xml, locationURL: loc)
        XCTAssertNotNil(device)
        XCTAssertEqual(device?.friendlyName, "客厅 Sony OLED 电视")
        XCTAssertEqual(device?.manufacturer, "Sony Corporation")
        XCTAssertEqual(device?.avTransportControlURL.absoluteString, "http://192.168.1.88:49152/upnp/control/AVTransport1")
        XCTAssertEqual(device?.renderingControlURL?.absoluteString, "http://192.168.1.88:49152/upnp/control/RenderingControl1")
    }

    func testDLNASOAPEnvelopesAndUPnPTime() {
        XCTAssertEqual(DLNAProtocolHelper.formatUPnPTime(3725), "01:02:05")
        let streamURL = URL(string: "https://cdn.example.com/live.m3u8?a=1&b=2")!
        let soap = DLNAProtocolHelper.buildSetAVTransportURIBody(streamURL: streamURL, title: "A & B <4K>")
        XCTAssertTrue(soap.contains("SetAVTransportURI"))
        XCTAssertTrue(soap.contains("https://cdn.example.com/live.m3u8?a=1&amp;b=2"))
        XCTAssertTrue(soap.contains("A &amp;amp; B &amp;lt;4K&amp;gt;"))
        XCTAssertFalse(soap.contains("<4K>"))
    }

    @MainActor
    func testKSAVPlayerBufferingProgressDecoupledFromLongForwardBuffer() {
        #if canImport(KSPlayer)
        // Even if AVPlayerItem pre-reads 60s ahead, resume threshold 3.0s reaches 100% after 3.0s loaded
        XCTAssertEqual(KSAVPlayer.computeBufferingProgress(loadedDuration: 3.0, resumeThreshold: 3.0), 100)
        XCTAssertEqual(KSAVPlayer.computeBufferingProgress(loadedDuration: 1.5, resumeThreshold: 3.0), 50)
        // Huge preferredForwardBufferDuration (e.g. 60s) is clamped to <= 4.0s denominator so playback never stalls for 30-60s
        XCTAssertEqual(KSAVPlayer.computeBufferingProgress(loadedDuration: 4.0, resumeThreshold: 60.0), 100)
        // Zero / invalid threshold never divides by zero
        XCTAssertEqual(KSAVPlayer.computeBufferingProgress(loadedDuration: 3.0, resumeThreshold: 0), 100)
        #endif
    }

    func testBilibiliPrioritizeCDNURLsRanksOfficialMirrorsAbovePCDN() {
        let mixed = [
            "https://xy123x45x67x89xy.mcdn.bilivideo.cn:4483/v1/resource/abc.m4s",
            "https://node01.szbdyd.com:8443/stream/abc.m4s",
            "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/abc.m4s",
            "https://cn-sh-fx-01-02.bilivideo.com/upgcxcode/abc.m4s"
        ]
        let sorted = BilibiliClient.prioritizeCDNURLs(mixed)
        XCTAssertEqual(sorted.first, "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/abc.m4s")
        XCTAssertTrue(sorted.last?.contains("mcdn.bilivideo.cn") == true || sorted.last?.contains("szbdyd.com") == true)
    }
}
