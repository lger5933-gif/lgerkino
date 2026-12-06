import XCTest
@testable import Lgerkino

final class IPTVParserTests: XCTestCase {
    func testParsesM3UWithBOMHeadersMultiLinesAndEPG() {
        let m3u = """
        \u{FEFF}#EXTM3U x-tvg-url="https://epg.example.com/e.xml.gz"
        #EXTINF:-1 tvg-id="CCTV1" tvg-name="CCTV-1 综合" tvg-logo="https://img.example.com/cctv1.png" group-title="央视高清",CCTV-1 综合
        #EXTVLCOPT:http-user-agent=LgerkinoPlayer/1.0
        #EXTVLCOPT:http-referrer=https://live.example.com/
        http://stream.example.com/cctv1/main.m3u8$主线1#http://stream.example.com/cctv1/bak.m3u8$备用线
        #EXTINF:-1 group-title="央视高清",CCTV-1 综合
        http://stream.example.com/cctv1/third.m3u8|User-Agent=CustomUA&Referer=https%3A%2F%2Fref.test
        #EXTINF:-1 tvg-name="电影,精选" group-title="影视频道",电影,精选
        http://stream.example.com/movie.flv
        """

        let parsed = IPTVParser.parse(content: m3u)
        XCTAssertEqual(parsed.epgUrl, "https://epg.example.com/e.xml.gz")
        XCTAssertEqual(parsed.groups, ["央视高清", "影视频道"])
        XCTAssertEqual(parsed.channels.count, 2)

        let cctv1 = parsed.channels[0]
        XCTAssertEqual(cctv1.name, "CCTV-1 综合")
        XCTAssertEqual(cctv1.tvgId, "CCTV1")
        XCTAssertEqual(cctv1.logo, "https://img.example.com/cctv1.png")
        XCTAssertEqual(cctv1.lines.count, 3)
        XCTAssertEqual(cctv1.lines[0].label, "主线1")
        XCTAssertEqual(cctv1.lines[0].headers?["User-Agent"], "LgerkinoPlayer/1.0")
        XCTAssertEqual(cctv1.lines[0].headers?["Referer"], "https://live.example.com/")
        XCTAssertEqual(cctv1.lines[1].label, "备用线")
        XCTAssertEqual(cctv1.lines[2].url, "http://stream.example.com/cctv1/third.m3u8")
        XCTAssertEqual(cctv1.lines[2].headers?["User-Agent"], "CustomUA")
        XCTAssertEqual(cctv1.lines[2].headers?["Referer"], "https://ref.test")

        XCTAssertEqual(parsed.channels[1].name, "电影,精选")
        XCTAssertEqual(parsed.channels[1].group, "影视频道")
    }

    func testParsesTVBoxTXTFormatWithGenresAndMultiLines() {
        let txt = """
        // comment line
        央视频道,#genre#
        CCTV5 体育,http://a.test/5.m3u8$高清#http://b.test/5.m3u8$流畅
        CCTV5 体育，http://c.test/5.m3u8$超清
        卫视频道,#genre#
        湖南卫视,http://a.test/hn.m3u8
        """

        let parsed = IPTVParser.parse(content: txt)
        XCTAssertEqual(parsed.groups, ["央视频道", "卫视频道"])
        XCTAssertEqual(parsed.channels.count, 2)
        XCTAssertEqual(parsed.channels[0].name, "CCTV5 体育")
        XCTAssertEqual(parsed.channels[0].lines.count, 3)
        XCTAssertEqual(parsed.channels[0].lines[2].label, "超清")
        XCTAssertEqual(parsed.channels[1].group, "卫视频道")
    }

    func testParsesXMLTVAndGzippedXMLTVAndResolvesCurrentNextProgram() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tv>
          <channel id="cctv1">
            <display-name>CCTV-1</display-name>
          </channel>
          <programme start="20261206190000 +0800" stop="20261206193000 +0800" channel="cctv1">
            <title>新闻联播</title>
            <desc>晚间新闻</desc>
          </programme>
          <programme start="20261206193000 +0800" stop="20261206200000 +0800" channel="cctv1">
            <title>天气预报</title>
          </programme>
        </tv>
        """
        let xmlData = Data(xml.utf8)
        let gzData = try NativeCompression.compressGzip(xmlData)

        let schedule = try EPGParser.parseXMLTV(data: gzData)
        XCTAssertGreaterThanOrEqual(schedule.channelCount, 1)

        let channel = LiveChannel(
            id: "ch-1",
            name: "CCTV-1 高清",
            group: "央视",
            tvgId: "cctv1",
            lines: [LiveStreamLine(url: "http://example.com/1.m3u8")]
        )
        let checkDate = try XCTUnwrap(EPGParser.parseXMLTVDate("20261206191500 +0800"))
        let nowNext = try XCTUnwrap(schedule.currentAndNext(for: channel, at: checkDate))

        XCTAssertEqual(nowNext.current?.title, "新闻联播")
        XCTAssertEqual(nowNext.next?.title, "天气预报")
        XCTAssertEqual(nowNext.current?.progress(at: checkDate) ?? 0, 0.5, accuracy: 0.01)
    }

    func testParsesJSONEPGSchedule() throws {
        let json = """
        {
          "channel_name": "CCTV6",
          "date": "2026-12-06",
          "epg_data": [
            { "start": "20:00", "end": "22:00", "title": "佳片有约" },
            { "start": "22:00", "end": "23:30", "title": "世界电影之旅" }
          ]
        }
        """
        let schedule = EPGParser.parseJSONEPG(data: Data(json.utf8))
        let channel = LiveChannel(
            id: "ch-6",
            name: "CCTV6 4K",
            group: "央视",
            lines: [LiveStreamLine(url: "http://example.com/6.m3u8")]
        )
        XCTAssertEqual(schedule.programs(for: channel).count, 2)
    }
}
