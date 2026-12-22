import Foundation
import XCTest
@testable import Lgerkino
#if canImport(UIKit)
import UIKit
#endif

final class FluidCinemaAndDiscoverTests: XCTestCase {

    func testPlaybackCheckpointStoreSyncRoundTripAndFiveSecondThrottle() {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-checkpoint-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("checkpoint.json")
        let store = PlaybackCheckpointStore(fileURL: fileURL)

        let t1 = MusicTrack(sourceKind: .netease, sourceID: "101", title: "Off The Record", artists: ["Ronny Jordan"], duration: 245)
        let t2 = MusicTrack(sourceKind: .netease, sourceID: "102", title: "So What", artists: ["Miles Davis"], duration: 562)

        let cp = PlaybackCheckpoint(
            queue: [t1, t2],
            currentTrackID: t2.id,
            currentIndex: 0, // intentionally stale index to verify currentTrackID resolution wins
            positionSeconds: 83.427,
            durationSeconds: 562,
            playbackMode: .shuffle,
            isPrivateFM: false,
            lyricOffset: -0.35
        )
        store.saveSync(cp)

        let loaded = store.load()
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.queue.count, 2)
        XCTAssertEqual(loaded?.resolvedTrackIndex(), 1)
        XCTAssertEqual(loaded?.positionMilliseconds, 83427)
        XCTAssertEqual(loaded?.playbackMode, .shuffle)
        XCTAssertEqual(loaded?.lyricOffset ?? 0, -0.35, accuracy: 0.001)

        // Same track & within 5s interval should be throttled
        let minorAdvance = PlaybackCheckpoint(
            queue: [t1, t2],
            currentTrackID: t2.id,
            currentIndex: 1,
            positionSeconds: 85.0,
            durationSeconds: 562,
            playbackMode: .shuffle,
            isPrivateFM: false,
            lyricOffset: -0.35
        )
        XCTAssertFalse(store.saveIfDue(minorAdvance, interval: 5.0))

        // Track change should bypass throttle immediately
        let switchedTrack = PlaybackCheckpoint(
            queue: [t1, t2],
            currentTrackID: t1.id,
            currentIndex: 0,
            positionSeconds: 1.0,
            durationSeconds: 245,
            playbackMode: .singleLoop,
            isPrivateFM: false,
            lyricOffset: 0
        )
        XCTAssertTrue(store.saveIfDue(switchedTrack, interval: 5.0))
        XCTAssertEqual(store.load()?.currentTrackID, t1.id)
        XCTAssertEqual(store.load()?.playbackMode, .singleLoop)
    }

    @MainActor
    func testMusicCoordinatorRestoresFromPlaybackCheckpointStore() {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-coord-cp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("checkpoint.json")
        let cpStore = PlaybackCheckpointStore(fileURL: fileURL)

        let track = MusicTrack(sourceKind: .netease, sourceID: "777", title: "Blue in Green", artists: ["Miles Davis"], duration: 337)
        cpStore.saveSync(
            PlaybackCheckpoint(
                queue: [track],
                currentTrackID: track.id,
                currentIndex: 0,
                positionSeconds: 124.5,
                durationSeconds: 337,
                playbackMode: .singleLoop,
                isPrivateFM: false,
                lyricOffset: 0.45
            )
        )

        let coordinator = MusicPlayerCoordinator(
            keychain: KeychainStore(service: "com.lgerkino.test.\(UUID().uuidString)"),
            checkpointStore: cpStore
        )
        XCTAssertEqual(coordinator.currentTrack?.id, track.id)
        XCTAssertEqual(coordinator.currentTime, 124.5, accuracy: 0.05)
        XCTAssertEqual(coordinator.playbackMode, .singleLoop)
        XCTAssertEqual(coordinator.lyricTimeOffset, 0.45, accuracy: 0.01)
    }

    func testTMDBPreferredLogoURLPrefersChinesePNGOverSVG() {
        let json = """
        {
          "logos": [
            {"iso_639_1": "zh", "file_path": "/vector_cn.svg", "vote_average": 9.0, "width": 800},
            {"iso_639_1": "en", "file_path": "/avengers_en.png", "vote_average": 8.5, "width": 1200},
            {"iso_639_1": "zh", "file_path": "/avengers_zh.png", "vote_average": 7.2, "width": 1000}
          ]
        }
        """
        let resolved = TMDBMetadataClient.decodePreferredLogoURL(
            data: Data(json.utf8),
            imageBaseURL: "https://image.tmdb.org/t/p"
        )
        XCTAssertEqual(resolved, "https://image.tmdb.org/t/p/w500/avengers_zh.png")
    }

    func testDefaultDockTabsMatchFourTabCinemaSpec() {
        XCTAssertEqual(AppTab.defaultDockTabs, [.discover, .watchNow, .bilibili, .library])
        XCTAssertFalse(AppTab.defaultDockTabs.contains(.music))
    }

    func testLockScreenNowPlayingArtworkEnforces1024Canvas() {
        #if canImport(UIKit)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600))
        let img = renderer.image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        }
        let artwork = MusicPlayerCoordinator.makeNowPlayingArtwork(from: img)
        XCTAssertEqual(artwork.bounds.width, 1024, accuracy: 1)
        XCTAssertEqual(artwork.bounds.height, 1024, accuracy: 1)
        let rendered = artwork.image(at: CGSize(width: 1024, height: 1024))
        XCTAssertNotNil(rendered)
        XCTAssertEqual(rendered?.size.width ?? 0, 1024, accuracy: 1)
        #endif
    }

    func testMusicRhythmEngineRespondsToPlaybackAndResetsWhenPaused() {
        let engine = MusicRhythmEngine.shared
        engine.configureForTrack(id: "track-rhythm-test-1")
        let playing = engine.sample(at: 100.0, isPlaying: true)
        XCTAssertGreaterThan(playing.energy, 0.1)
        XCTAssertGreaterThan(playing.bass, 0.1)

        engine.reset()
        let paused = engine.sample(at: 100.1, isPlaying: false)
        XCTAssertEqual(paused.energy, 0, accuracy: 0.001)
    }

    func testMusicImageCacheBuildsMainlandFallbackCandidatesForNeteaseAndApple() {
        let neteaseURLs = KinoImageCache.candidateURLs(
            for: "https://p1.music.126.net/abc/12345.jpg?param=800y800",
            maxPixelSize: 960
        )
        XCTAssertGreaterThanOrEqual(neteaseURLs.count, 3)
        XCTAssertEqual(neteaseURLs.first?.absoluteString, "https://p1.music.126.net/abc/12345.jpg?param=800y800")
        XCTAssertTrue(neteaseURLs.contains { $0.absoluteString == "https://p1.music.126.net/abc/12345.jpg?param=500y500" })
        XCTAssertTrue(neteaseURLs.contains { $0.absoluteString == "https://p1.music.126.net/abc/12345.jpg" })

        let appleURLs = KinoImageCache.candidateURLs(
            for: "https://is1-ssl.mzstatic.com/image/thumb/Music/v4/11/22/33/800x800bb.jpg",
            maxPixelSize: 960
        )
        XCTAssertEqual(appleURLs.count, 2)
        XCTAssertEqual(appleURLs.last?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/Music/v4/11/22/33/600x600bb.jpg")
    }

    func testLockScreenAnimatedArtworkPreviewDimensions() {
        #if canImport(UIKit)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600))
        let img = renderer.image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        }
        let preview1x1 = MusicAnimatedArtworkGenerator.renderPreviewImage(from: img, aspect: .square1x1, isDark: true)
        let preview3x4 = MusicAnimatedArtworkGenerator.renderPreviewImage(from: img, aspect: .tall3x4, isDark: true)
        XCTAssertEqual(preview1x1.size.width, 640, accuracy: 1)
        XCTAssertEqual(preview1x1.size.height, 640, accuracy: 1)
        XCTAssertEqual(preview3x4.size.width, 600, accuracy: 1)
        XCTAssertEqual(preview3x4.size.height, 800, accuracy: 1)
        #endif
    }
}
