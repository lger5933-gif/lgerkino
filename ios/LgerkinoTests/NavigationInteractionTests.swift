import XCTest
import SwiftUI
@testable import Lgerkino

final class NavigationInteractionTests: XCTestCase {
    func testDockGapsSplitAtVisualMidpointInBothDirections() throws {
        for width: CGFloat in [288, 343, 361, 420] {
            let spacing: CGFloat = width == 420 ? 6 : 2
            for count in 4...5 {
                let rail = try XCTUnwrap(KinoLayoutMetrics.SelectionTrack(width: width - 12, count: count, spacing: spacing))
                XCTAssertEqual(CGFloat(count) * rail.pitch - spacing, width - 12, accuracy: 0.001)
                XCTAssertGreaterThanOrEqual(rail.slotWidth, 44)
                for index in 1..<count {
                    let midpoint = 6 + CGFloat(index) * rail.pitch - spacing / 2
                    for rtl in [false, true] {
                        let before = KinoLayoutMetrics.dockIndex(x: midpoint - 0.1, width: width, count: count, spacing: spacing, rtl: rtl)
                        let after = KinoLayoutMetrics.dockIndex(x: midpoint + 0.1, width: width, count: count, spacing: spacing, rtl: rtl)
                        XCTAssertEqual(before, rtl ? count - index : index - 1)
                        XCTAssertEqual(after, rtl ? count - index - 1 : index)
                    }
                }
            }
        }
    }

    func testVerticalScrollAndWithdrawnGesturesReleaseGlassPreview() {
        let accepts = KinoLayoutMetrics.acceptsSelectionDrag
        XCTAssertTrue(accepts(CGSize(width: 30, height: -7)))
        XCTAssertTrue(accepts(CGSize(width: -120, height: 8)))
        XCTAssertFalse(accepts(CGSize(width: 20, height: 48)))
        XCTAssertFalse(accepts(CGSize(width: 120, height: -60)))
        XCTAssertFalse(accepts(CGSize(width: 16, height: -16)))
        XCTAssertFalse(accepts(CGSize(width: 3, height: 0)))
        XCTAssertFalse(accepts(CGSize(width: CGFloat.infinity, height: 0)))
    }

    func testSelectorHandlesTransientGeometryDuringResize() {
        typealias Track = KinoLayoutMetrics.SelectionTrack
        XCTAssertNil(Track(width: 20, count: 5, spacing: 6))
        XCTAssertNil(Track(width: 320, count: 0, spacing: 0))
        XCTAssertNil(Track(width: .nan, count: 3, spacing: 0))
        XCTAssertNil(Track(width: 320, count: 4, spacing: .infinity))
        XCTAssertEqual(Track(width: 320, count: 1, spacing: 6)?.index(at: 400, rtl: true), 0)
    }
}
