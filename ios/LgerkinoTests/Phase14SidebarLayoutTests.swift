import XCTest
@testable import Lgerkino

final class Phase14SidebarLayoutTests: XCTestCase {
    func testPreviewAndStableSelectionAfterReorder() {
        let tabs: [AppTab] = [.library, .search, .cinema]
        XCTAssertEqual(KinoLayoutMetrics.highlightedTab(tabs, selected: .cinema, preview: 1), .search)
        XCTAssertEqual(KinoLayoutMetrics.highlightedTab(tabs, selected: .cinema, preview: 5), .cinema)
        XCTAssertEqual(KinoLayoutMetrics.highlightedTab(tabs.reversed().map { $0 }, selected: .cinema, preview: nil), .cinema)
        XCTAssertNil(KinoLayoutMetrics.highlightedTab([], selected: .cinema, preview: nil))
    }

    func testSidebarUsesDiscreteFinalWidths() {
        XCTAssertEqual(KinoLayoutMetrics.sidebarWidth(windowWidth: 1024, compact: false), 196)
        XCTAssertEqual(KinoLayoutMetrics.sidebarWidth(windowWidth: 1194, compact: false), 214)
        XCTAssertEqual(KinoLayoutMetrics.sidebarWidth(windowWidth: 760, compact: true), 72)
    }

    func testSidebarContentWidthNeverCrossesGridThresholdsDuringAnimation() {
        let expanded = KinoLayoutMetrics.sidebarContentWidth(windowWidth: 1024, compact: false)
        let compact = KinoLayoutMetrics.sidebarContentWidth(windowWidth: 1024, compact: true)

        XCTAssertEqual(expanded, 828)
        XCTAssertEqual(compact, 952)
        XCTAssertEqual(KinoLayoutMetrics.posterColumnCount(forWidth: expanded), 5)
        XCTAssertEqual(KinoLayoutMetrics.posterColumnCount(forWidth: compact), 6)
    }

    func testSidebarAvailabilityThreshold() {
        XCTAssertFalse(KinoLayoutMetrics.shouldUseSidebarShell(isRegular: true, windowWidth: 659))
        XCTAssertTrue(KinoLayoutMetrics.shouldUseSidebarShell(isRegular: true, windowWidth: 660))
        XCTAssertFalse(KinoLayoutMetrics.shouldUseSidebarShell(isRegular: false, windowWidth: 1024))
    }
}
