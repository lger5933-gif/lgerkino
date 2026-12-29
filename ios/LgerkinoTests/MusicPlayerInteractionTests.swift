import XCTest
import SwiftUI
import UIKit
@testable import Lgerkino

final class MusicPlayerInteractionTests: XCTestCase {
    func testSeekDoesNotTransferAcrossTrackChanges() {
        var gesture = MusicScrubSession()
        XCTAssertEqual(gesture.update(x: 25, width: 100, generation: 7, duration: 240), 60)
        XCTAssertNil(gesture.update(x: 90, width: 100, generation: 8, duration: 200))
        XCTAssertFalse(gesture.accepts(8))
        XCTAssertEqual(gesture.fraction, 0.25)
        gesture = MusicScrubSession()
        XCTAssertEqual(gesture.update(x: 110, width: 100, generation: 8, duration: 200), 200)
        XCTAssertEqual(gesture.update(x: -8, width: 100, generation: 8, duration: 200), 0)
    }

    func testUnknownDurationAndNonFiniteGeometryCannotSeek() {
        var gesture = MusicScrubSession()
        XCTAssertNil(gesture.update(x: 1, width: 0, generation: 1, duration: 100))
        XCTAssertNil(gesture.update(x: .nan, width: 1, generation: 1, duration: 100))
        XCTAssertNil(gesture.update(x: 1, width: 8, generation: 1, duration: .infinity))
        XCTAssertNil(gesture.update(x: 1, width: 8, generation: 1, duration: 0))
        XCTAssertEqual(MusicScrubSession.timestamp(.nan), "--:--")
        XCTAssertEqual(MusicScrubSession.timestamp(60.99), "01:00")
        XCTAssertEqual(MusicScrubSession.timestamp(3661), "1:01:01")
    }

    func testFlickDoesNotEmitAHapticOnEveryFrame() {
        var gesture = MusicScrubSession()
        _ = gesture.update(x: 10, width: 100, generation: 3, duration: 180)
        XCTAssertTrue(gesture.shouldPulse(at: 0))
        _ = gesture.update(x: 90, width: 100, generation: 3, duration: 180)
        XCTAssertFalse(gesture.shouldPulse(at: 0.01))
        XCTAssertTrue(gesture.shouldPulse(at: 0.1))
        XCTAssertFalse(gesture.shouldPulse(at: 0.3))
    }

    func testWidePhoneUsesCompactControls() {
        XCTAssertFalse(MusicCoverLayout.usesWideGallery(CGSize(width: 844, height: 390)))
        XCTAssertFalse(MusicCoverLayout.usesWideGallery(CGSize(width: 932, height: 430)))
        XCTAssertTrue(MusicCoverLayout.usesWideGallery(CGSize(width: 1024, height: 768)))
        XCTAssertFalse(MusicCoverLayout.usesWideGallery(CGSize(width: 768, height: 1024)))
    }

    @MainActor
    func testSeekBarKeepsFixedHeightInBothThemes() {
        let clock = MusicPlaybackClock()
        for seed in [nil, "paper"] as [String?] {
            let bar = MusicSeekBar(clock: clock, palette: MusicCanvasPalette(isDark: seed == nil),
                                   waveformSeed: seed, onSeek: { _ in })
            let host = UIHostingController(rootView: bar)
            for duration in [0.0, 181, 5400] {
                clock.duration = duration
                let size = host.sizeThatFits(in: CGSize(width: 235, height: 180))
                XCTAssertEqual(size.height, 48, accuracy: 0.5)
            }
        }
    }
}
