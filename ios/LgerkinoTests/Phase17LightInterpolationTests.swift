import XCTest
@testable import Lgerkino

final class Phase17LightInterpolationTests: XCTestCase {
    func testLightOutputRateIs30HzGrid() {
        XCTAssertEqual(VideoFrameRateGrid.lightOutputRate(forSourceFPS: 24_000.0 / 1001.0), 30_000.0 / 1001.0, accuracy: 0.0001)
        XCTAssertEqual(VideoFrameRateGrid.lightOutputRate(forSourceFPS: 30_000.0 / 1001.0), 30_000.0 / 1001.0, accuracy: 0.0001)
        XCTAssertEqual(VideoFrameRateGrid.lightOutputRate(forSourceFPS: 25.0), 30.0, accuracy: 0.0001)
        XCTAssertEqual(VideoFrameRateGrid.lightOutputRate(forSourceFPS: 24.0), 30.0, accuracy: 0.0001)
    }

    func testLightSmoothingOnlyBelowAbout1_2xOn24fps() {
        XCTAssertTrue(VideoFrameRateGrid.needsLightSmoothing(sourceInterval: 1.0 / 24.0, playbackRate: 1.0))
        XCTAssertTrue(VideoFrameRateGrid.needsLightSmoothing(sourceInterval: 1.0 / 24.0, playbackRate: 0))
        XCTAssertTrue(VideoFrameRateGrid.needsLightSmoothing(sourceInterval: 1.0 / 25.0, playbackRate: 1.0))
        XCTAssertFalse(VideoFrameRateGrid.needsLightSmoothing(sourceInterval: 1.0 / 24.0, playbackRate: 1.2))
        XCTAssertFalse(VideoFrameRateGrid.needsLightSmoothing(sourceInterval: 1.0 / 24.0, playbackRate: 2.0))
        XCTAssertFalse(VideoFrameRateGrid.needsLightSmoothing(sourceInterval: 1.0 / 30.0, playbackRate: 1.0))
        XCTAssertFalse(VideoFrameRateGrid.needsLightSmoothing(sourceInterval: 1.0 / 60.0, playbackRate: 1.0))
    }

    func testSnappedGridSynthesizesAtMostOneFramePerPair() {
        let interval = 1001.0 / 24_000.0
        let rate = 30_000.0 / 1001.0
        var outputs = 0
        var synthesized = 0
        for n in 0..<240 {
            let start = Double(n) * interval
            let slots = VideoFrameRateGrid.computeSlots(
                start: start,
                end: start + interval,
                origin: 0,
                outputRate: rate,
                snap: VideoFrameRateGrid.lightSnap
            )
            let interior = slots.filter { $0.phase > 0 && $0.phase < 1 }
            XCTAssertLessThanOrEqual(interior.count, 1)
            for slot in interior {
                XCTAssertGreaterThanOrEqual(slot.phase, Float(VideoFrameRateGrid.lightSnap) - 0.001)
                XCTAssertLessThanOrEqual(slot.phase, Float(1 - VideoFrameRateGrid.lightSnap) + 0.001)
            }
            outputs += slots.count
            synthesized += interior.count
        }
        // 10s of 23.976fps -> ~300 output frames on the 29.97Hz grid, about 120 of them synthesized.
        XCTAssertTrue(abs(outputs - 300) <= 1, "outputs \(outputs)")
        XCTAssertLessThanOrEqual(synthesized, 130)
    }

    func testDefaultSnapIsUnchanged() {
        let slots = VideoFrameRateGrid.computeSlots(start: 0, end: 1.0 / 24.0, origin: 0, outputRate: 60)
        XCTAssertEqual(slots.map(\.phase), VideoFrameRateGrid.computeSlots(start: 0, end: 1.0 / 24.0, origin: 0, outputRate: 60, snap: 0.03).map(\.phase))
    }
}
