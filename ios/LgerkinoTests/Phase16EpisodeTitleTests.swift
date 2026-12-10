import XCTest
@testable import Lgerkino

final class Phase16EpisodeTitleTests: XCTestCase {
    func testCleanTurnsReleaseFileNamesIntoReadableLabels() {
        XCTAssertEqual(KinoEpisodeTitle.clean("[2.0GB]S02E01.2019.HD1080P.X264.AAC.English.CHS-ENG.mp4"), "S02E01")
        XCTAssertEqual(KinoEpisodeTitle.clean("[1.3GB]S01E09.mp4【第一季】"), "S01E09")
        XCTAssertEqual(KinoEpisodeTitle.clean("第05集"), "第05集")
        XCTAssertEqual(KinoEpisodeTitle.clean("EP12"), "第12集")
        XCTAssertEqual(KinoEpisodeTitle.clean("07"), "第7集")
        XCTAssertEqual(KinoEpisodeTitle.clean("Movie.Name.2019.1080p.WEB-DL.mkv"), "Movie Name")
        XCTAssertEqual(KinoEpisodeTitle.clean("[4K]蓝光原盘.mkv"), "蓝光原盘")
    }

    func testCleanLeavesOrdinaryNamesUntouched() {
        XCTAssertEqual(KinoEpisodeTitle.clean("正片"), "正片")
        XCTAssertEqual(KinoEpisodeTitle.clean("特别篇 2019"), "特别篇 2019")
        XCTAssertEqual(KinoEpisodeTitle.clean("CCTV-1"), "CCTV-1")
        XCTAssertEqual(KinoEpisodeTitle.clean("第十二集"), "第十二集")
    }

    func testCompactUsesEpisodeNumberForSeasonEpisodeNames() {
        XCTAssertEqual(KinoEpisodeTitle.compact("[2.0GB]S02E01.2019.HD1080P.X264.AAC.English.CHS-ENG.mp4"), "第1集")
        XCTAssertEqual(KinoEpisodeTitle.compact("Yellowstone.S02 E03.1080p"), "第3集")
        XCTAssertEqual(KinoEpisodeTitle.compact("正片"), "正片")
    }
}
