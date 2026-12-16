import CoreVideo
import XCTest
@testable import Lgerkino

final class Phase20Smooth60AndPowerTests: XCTestCase {

    // MARK: - Smart LTPO Power Policy

    func testSmartLTPODoesNotRunPermanentDisplayLinkWhileBrowsing() {
        XCTAssertFalse(
            ProMotionRatePolicy.requiresActiveDisplayLink(
                isAppActive: true,
                screenMaxFPS: 120,
                proMotionEnabled: true,
                isPlaybackActive: false,
                isInterpolating60FPS: false,
                isMeasuringTelemetry: false,
                thermalState: .nominal,
                isLowPowerMode: false
            )
        )
    }

    func testSmartLTPOActivatesDisplayLinkFor60FPSInterpolationOrTelemetryOnly() {
        // Non-interpolated playback without telemetry: zero extra CADisplayLink overhead
        XCTAssertFalse(
            ProMotionRatePolicy.requiresActiveDisplayLink(
                isAppActive: true,
                screenMaxFPS: 120,
                proMotionEnabled: true,
                isPlaybackActive: true,
                isInterpolating60FPS: false,
                isMeasuringTelemetry: false,
                thermalState: .nominal,
                isLowPowerMode: false
            )
        )

        // 60fps interpolated playback on 120Hz panel: active integer-cadence display link
        XCTAssertTrue(
            ProMotionRatePolicy.requiresActiveDisplayLink(
                isAppActive: true,
                screenMaxFPS: 120,
                proMotionEnabled: true,
                isPlaybackActive: true,
                isInterpolating60FPS: true,
                isMeasuringTelemetry: false,
                thermalState: .fair,
                isLowPowerMode: false
            )
        )

        // Low power or background disables display link cleanly
        XCTAssertFalse(
            ProMotionRatePolicy.requiresActiveDisplayLink(
                isAppActive: false,
                screenMaxFPS: 120,
                proMotionEnabled: true,
                isPlaybackActive: true,
                isInterpolating60FPS: true,
                isMeasuringTelemetry: true,
                thermalState: .nominal,
                isLowPowerMode: false
            )
        )
        XCTAssertFalse(
            ProMotionRatePolicy.requiresActiveDisplayLink(
                isAppActive: true,
                screenMaxFPS: 120,
                proMotionEnabled: true,
                isPlaybackActive: true,
                isInterpolating60FPS: true,
                isMeasuringTelemetry: false,
                thermalState: .nominal,
                isLowPowerMode: true
            )
        )
    }

    // MARK: - True 60fps Cadence & Panoramic Pan Cut Detection

    func testFull60FPSSnapPreservesInteriorInterpolatedPhasesFor24fps() {
        let interval = 1001.0 / 24_000.0
        let rate = VideoFrameRateGrid.outputRate(forSourceFPS: 24_000.0 / 1001.0)
        let snap = VideoFrameRateGrid.snapThreshold(forOutputRate: rate)
        XCTAssertEqual(snap, VideoFrameRateGrid.fullSnap, accuracy: 0.0001)

        var totalSlots = 0
        var synthesized = 0
        for n in 0..<120 {
            let start = Double(n) * interval
            let slots = VideoFrameRateGrid.computeSlots(
                start: start,
                end: start + interval,
                origin: 0,
                outputRate: rate,
                snap: snap
            )
            totalSlots += slots.count
            synthesized += slots.filter { $0.phase > 0 && $0.phase < 1 }.count
        }
        // 5s of 23.976fps -> ~300 output frames on 59.94Hz grid; with 0.03 snap, ~240 frames are synthesized
        // (previously lightSnap=0.22 snapped ~40% of 60Hz phases to real frames and caused visible judder).
        XCTAssertTrue(abs(totalSlots - 300) <= 2, "totalSlots \(totalSlots)")
        XCTAssertGreaterThan(synthesized, 210)
    }

    func testPanoramicPanDoesNotFalselyTriggerHardSceneCut() {
        // Coherent wide panoramic pan: many pixels shift locally (highDeltaRatio ~ 0.56),
        // but overall scene brightness distribution barely changes (histDiff ~ 0.09).
        XCTAssertFalse(
            VideoFrameRateGrid.isHardSceneCut(
                histDiff: 0.09,
                meanDiff: 18.0,
                highDeltaRatio: 0.56
            )
        )
        // Genuine hard camera cut: both histogram and pixel diffs spike.
        XCTAssertTrue(
            VideoFrameRateGrid.isHardSceneCut(
                histDiff: 0.48,
                meanDiff: 32.0,
                highDeltaRatio: 0.70
            )
        )
    }

    // MARK: - 4K Work-Resolution Ladder & 10-Bit Format Detection

    func testVideo4KSmoothPlannerStepsCleanlyFromNativeTo1080pTo720p() {
        let native4K = Video4KSmoothPlanner.dimensions(sourceWidth: 3840, sourceHeight: 2160, tier: .native)
        XCTAssertEqual(native4K.width, 3840)
        XCTAssertEqual(native4K.height, 2160)

        let p1080 = Video4KSmoothPlanner.dimensions(sourceWidth: 3840, sourceHeight: 2160, tier: .p1080)
        XCTAssertEqual(p1080.width, 1920)
        XCTAssertEqual(p1080.height, 1080)

        let p720 = Video4KSmoothPlanner.dimensions(sourceWidth: 3840, sourceHeight: 2160, tier: .p720)
        XCTAssertEqual(p720.width, 1280)
        XCTAssertEqual(p720.height, 720)

        // Ultrawide 4K (3840x1600) preserves even 16x2 alignment
        let scope1080 = Video4KSmoothPlanner.dimensions(sourceWidth: 3840, sourceHeight: 1600, tier: .p1080)
        XCTAssertEqual(scope1080.width % 16, 0)
        XCTAssertEqual(scope1080.height % 2, 0)
        XCTAssertLessThanOrEqual(scope1080.width, 1920)
    }

    func testPixelFormatBitDepthClassificationForMetalComposer() {
        XCTAssertTrue(Video4KSmoothPlanner.is10BitBiPlanar(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange))
        XCTAssertTrue(Video4KSmoothPlanner.is10BitBiPlanar(kCVPixelFormatType_420YpCbCr10BiPlanarFullRange))
        XCTAssertFalse(Video4KSmoothPlanner.is10BitBiPlanar(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange))

        XCTAssertTrue(Video4KSmoothPlanner.is8BitBiPlanar(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange))
        XCTAssertTrue(Video4KSmoothPlanner.is8BitBiPlanar(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange))
        XCTAssertFalse(Video4KSmoothPlanner.is8BitBiPlanar(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange))
    }

    // MARK: - Poster Image Quantized Bucket Consistency

    #if canImport(UIKit)
    func testQuantizedPixelBucketsMatchAcrossCallers() {
        XCTAssertEqual(KinoImageCache.quantizedPixelBucket(120), 160)
        XCTAssertEqual(KinoImageCache.quantizedPixelBucket(200), 480)
        XCTAssertEqual(KinoImageCache.quantizedPixelBucket(240), 480)
        XCTAssertEqual(KinoImageCache.quantizedPixelBucket(460), 480)
        XCTAssertEqual(KinoImageCache.quantizedPixelBucket(520), 480)
        XCTAssertEqual(KinoImageCache.quantizedPixelBucket(960), 960)
    }
    #endif

    // MARK: - Hold 2x Speed Swipe-Down Lock State Machine

    @MainActor
    func testHoldSpeedLockAndUnlockRestoresOriginalRate() {
        let coordinator = PlayerCoordinator()
        coordinator.preferredHoldSpeed = 2.0
        coordinator.playbackRate = 1.25

        // Begin long-press hold -> 2.0x active, not yet locked
        coordinator.beginHoldSpeed()
        XCTAssertTrue(coordinator.isHoldSpeedActive)
        XCTAssertFalse(coordinator.isHoldSpeedLocked)
        XCTAssertEqual(coordinator.activeHoldSpeed, 2.0, accuracy: 0.001)

        // Swipe down -> lock 2.0x; releasing finger (`endHoldSpeed`) must keep 2.0x locked
        coordinator.lockHoldSpeed()
        XCTAssertTrue(coordinator.isHoldSpeedLocked)
        coordinator.endHoldSpeed()
        XCTAssertTrue(coordinator.isHoldSpeedActive)
        XCTAssertTrue(coordinator.isHoldSpeedLocked)

        // Tap top pill (`unlockHoldSpeed`) -> cleanly restores 1.25x
        coordinator.unlockHoldSpeed()
        XCTAssertFalse(coordinator.isHoldSpeedActive)
        XCTAssertFalse(coordinator.isHoldSpeedLocked)
        XCTAssertEqual(coordinator.playbackRate, 1.25, accuracy: 0.001)

        // Manual speed change while locked also clears lock
        coordinator.beginHoldSpeed()
        coordinator.lockHoldSpeed()
        XCTAssertTrue(coordinator.isHoldSpeedLocked)
        coordinator.setPlaybackRate(1.5)
        XCTAssertFalse(coordinator.isHoldSpeedLocked)
        XCTAssertFalse(coordinator.isHoldSpeedActive)
        XCTAssertEqual(coordinator.playbackRate, 1.5, accuracy: 0.001)
    }

    // MARK: - High-Speed 2x Playback & SDR-to-HDR 60Hz Wall-Clock Pacing

    func testHighSpeedLookaheadAndLeadStayBoundedInsideDecoderWindow() {
        // 1x interpolating: keeps full 0.45s lookahead for VT ML interpolation
        XCTAssertEqual(
            VideoHighSpeedPacing.pullLookaheadHostSeconds(baseLookahead: 0.45, playbackRate: 1.0, isInterpolating: true),
            0.45,
            accuracy: 0.0001
        )
        // 2x non-interpolating (hold-2x or 60fps @ 2x): media lookahead capped to 0.16s -> 0.08s host time
        XCTAssertEqual(
            VideoHighSpeedPacing.pullLookaheadHostSeconds(baseLookahead: 0.45, playbackRate: 2.0, isInterpolating: false),
            0.08,
            accuracy: 0.0001
        )
        // Presentation lead scales with playback rate to preserve 55ms wall-clock scheduling headroom at 2x
        XCTAssertEqual(
            VideoHighSpeedPacing.presentLeadItemSeconds(baseLead: 0.055, playbackRate: 2.0),
            0.110,
            accuracy: 0.0001
        )
    }

    func testHighSpeedPacingCaps1080p60At2xToSmooth60HzWallClock() {
        let interval60 = 1.0 / 60.0
        // 1x 60fps -> no frame skipping
        XCTAssertEqual(
            VideoHighSpeedPacing.minimumMediaStep(sourceInterval: interval60, playbackRate: 1.0),
            0,
            accuracy: 0.0001
        )
        // 2x 30fps (= 60fps wall-clock) -> already 60fps, no frame skipping
        XCTAssertEqual(
            VideoHighSpeedPacing.minimumMediaStep(sourceInterval: 1.0 / 30.0, playbackRate: 2.0),
            0,
            accuracy: 0.0001
        )
        // 2x 60fps (= 120fps wall-clock) -> paces to 1/30s media step (= exact 60Hz wall-clock!)
        let step = VideoHighSpeedPacing.minimumMediaStep(sourceInterval: interval60, playbackRate: 2.0)
        XCTAssertEqual(step, 2.0 / 60.0, accuracy: 0.0001)

        // Frame 1 at +16.67ms is skipped; Frame 2 at +33.33ms is kept
        XCTAssertTrue(
            VideoHighSpeedPacing.shouldSkipFrameForHighSpeedCap(
                frameTime: 1.0 + interval60,
                lastKeptTime: 1.0,
                sourceInterval: interval60,
                playbackRate: 2.0
            )
        )
        XCTAssertFalse(
            VideoHighSpeedPacing.shouldSkipFrameForHighSpeedCap(
                frameTime: 1.0 + 2 * interval60,
                lastKeptTime: 1.0,
                sourceInterval: interval60,
                playbackRate: 2.0
            )
        )
    }
}
