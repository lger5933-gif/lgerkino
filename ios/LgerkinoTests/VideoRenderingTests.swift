import CoreVideo
import Metal
import XCTest
@testable import Lgerkino

final class VideoRenderingTests: XCTestCase {
    @MainActor
    func testLongVideoDanmuFollowsSeeksBeyondFirstHour() {
        XCTAssertEqual(DanmuEngine.segmentIndex(at: .nan), 1)
        XCTAssertEqual(DanmuEngine.segmentIndex(at: -5), 1)
        XCTAssertEqual(DanmuEngine.segmentIndex(at: 359.99), 1)
        XCTAssertEqual(DanmuEngine.segmentIndex(at: 360), 2)
        XCTAssertEqual(DanmuEngine.segmentIndex(at: 7200), 21)
    }

    @MainActor
    func testInlineTeardownClearsPositionAndFailure() {
        let session = InlineWatchSession()
        session.duration = 900
        session.currentTime = 124
        session.errorMessage = "failed"
        session.teardown()
        XCTAssertEqual(session.duration, 0)
        XCTAssertEqual(session.currentTime, 0)
        XCTAssertNil(session.errorMessage)
        session.play()
        XCTAssertFalse(session.isPlaying)
    }

    func testRoundedTimestampsNeverDuplicateSlots() {
        let times = (0...300).map { (Double($0) / 30 * 1000).rounded() / 1000 }
        var slots: [Double] = []
        for (a, b) in zip(times, times.dropFirst()) {
            slots += VideoFrameRateGrid.computeSlots(start: a, end: b, origin: 0, outputRate: 60).map(\.time)
        }
        XCTAssertEqual(slots.count, 600)
        XCTAssertEqual(Set(slots).count, slots.count)
        XCTAssertTrue(VideoFrameRateGrid.computeSlots(start: 1, end: .infinity, origin: 0, outputRate: 60).isEmpty)
    }

    func testExplicitSmoothingFallsBackToPictureOnlyWhenUnavailable() {
        let config = VideoEnhancementConfig(smoothMotion60FPS: true, nativeQualityEnhancement: true)
        XCTAssertEqual(VideoEnhancementPipelineMode.resolve(config: config, supportsInterpolation: true), .interpolation)
        XCTAssertEqual(VideoEnhancementPipelineMode.resolve(config: config, supportsInterpolation: false,
                                                          supportsEnhancement: true), .directCinema)
        XCTAssertEqual(VideoEnhancementPipelineMode.resolve(config: config, supportsInterpolation: true,
                                                          sourceIsHDR: true), .off)
    }

    private func frame(shift: Int) throws -> CVPixelBuffer {
        var value: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        XCTAssertEqual(CVPixelBufferCreate(nil, 160, 96, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                           attrs as CFDictionary, &value), kCVReturnSuccess)
        let buffer = try XCTUnwrap(value)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let yPlane = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<96 {
            for x in 0..<160 {
                let u = x - shift + 160
                let pattern = (u * 37 + y * 11 + u * y * 7) % 197
                yPlane[y * stride + x] = UInt8(24 + pattern)
            }
        }
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * 48)
        return buffer
    }

    private func luma(_ buffer: CVPixelBuffer) throws -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        return (12..<84).flatMap { y in Array(UnsafeBufferPointer(start: bytes + y * stride + 12, count: 136)) }
    }

    func testMetalChangesPictureAndSynthesizesMovingFrame() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal device unavailable") }
        let a = try frame(shift: 0)
        let b = try frame(shift: 6)
        let enhancer = try XCTUnwrap(MetalCinemaEnhancer())
        let enhanced = try XCTUnwrap(enhancer.enhance(a))
        let first = try luma(a)
        let second = try luma(b)
        XCTAssertTrue(try luma(enhanced) != first)
        let engine = try XCTUnwrap(MetalMotionInterpolator())
        guard case .frames(let made, true) = engine.interpolate(previous: a, next: b, phases: [0.5]) else {
            return XCTFail("A coherent six-pixel translation must produce a motion frame")
        }
        let middle = try luma(XCTUnwrap(made.first))
        XCTAssertTrue(middle != first && middle != second)
        let expected = try luma(frame(shift: 3))
        func error(_ pixels: [UInt8]) -> Int {
            zip(pixels, expected).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        }
        XCTAssertLessThan(error(middle), min(error(first), error(second)))
    }
}
