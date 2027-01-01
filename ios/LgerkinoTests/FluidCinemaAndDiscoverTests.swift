import AVFoundation
import Foundation
import SwiftUI
import XCTest
@testable import Lgerkino
#if canImport(UIKit)
import UIKit
#endif

final class FluidCinemaAndDiscoverTests: XCTestCase {
    func testIndexedHomePreservesPriorityWhileDeduplicatingTenSites() {
        var rows: [VodSourceAggregator.HomeRow] = []
        for site in 0..<10 {
            let items = (0..<40).map { n in
                VodItem(siteId: String(site), siteName: site == 5 ? "蓝光" : "普通",
                        vodId: String(n), vodName: "电影 \(n)【线路\(site)】", vodPic: "poster")
            }
            rows.append(contentsOf: VodSourceAggregator.indexed(items))
        }
        let merged = VodSourceAggregator.mergeRows(rows + Array(rows.prefix(40)))
        XCTAssertEqual(merged.count, 40)
        XCTAssertEqual(merged.map(\.normalizedTitle), (0..<40).map { "电影\($0)" })
        XCTAssertTrue(merged.allSatisfy { $0.primary.siteId == "5" && $0.sourceCount == 10 })
        XCTAssertEqual(merged.first?.sources.map(\.siteId), (0..<10).map { String($0) })
    }

    func testCancelledPosterDoesNotConsumeNextPermit() async {
        let gate = KinoImageDecodeGate(maxConcurrent: 1)
        let acquired = await gate.acquire()
        XCTAssertTrue(acquired)
        let obsolete = Task { await gate.acquire() }
        try? await Task.sleep(nanoseconds: 20_000_000)
        obsolete.cancel()
        await gate.release()
        let tookSlot = await obsolete.value
        if tookSlot { await gate.release() }
        let next = await gate.acquire()
        XCTAssertTrue(next)
        await gate.release()
    }

    func testCheckpointRetainsPlayingItemBeyondFirstTwoHundred() {
        let tracks = (0..<510).map { MusicTrack(sourceKind: .netease, sourceID: String($0), title: "Track", artists: []) }
        for i in [0, 199, 200, 366, 509] {
            let checkpoint = PlaybackCheckpoint(queue: tracks, currentTrackID: tracks[i].id, currentIndex: i,
                positionSeconds: 82, durationSeconds: 192, playbackMode: .listLoop, isPrivateFM: false, lyricOffset: 0)
            XCTAssertEqual(checkpoint.queue.count, 200)
            XCTAssertEqual(checkpoint.queue[checkpoint.resolvedTrackIndex()].id, tracks[i].id)
        }
    }

    func testArtworkIdentityTracksPixelsAspectAndTheme() {
        func fixture(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
            }
        }
        typealias Encoder = MusicAnimatedArtworkGenerator
        let red = Encoder.sourceKey(fixture(.red))
        XCTAssertEqual(red, Encoder.sourceKey(fixture(.red)))
        XCTAssertNotEqual(red, Encoder.sourceKey(fixture(.blue)))
        let dark = Encoder.variantID(red, aspect: .tall3x4, isDark: true)
        XCTAssertNotEqual(dark, Encoder.variantID(red, aspect: .square1x1, isDark: true))
        XCTAssertNotEqual(dark, Encoder.variantID(red, aspect: .tall3x4, isDark: false))
    }

    @MainActor
    func testClearingLastTrackRemovesCheckpointAndCancelsPlayback() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let checkpoints = PlaybackCheckpointStore(fileURL: dir.appendingPathComponent("checkpoint.json"))
        let store = MusicStore(baseDirectory: dir)
        let player = MusicPlayerCoordinator(keychain: KeychainStore(service: UUID().uuidString),
                                            store: store, checkpointStore: checkpoints)
        let track = MusicTrack(sourceKind: .netease, sourceID: "test", title: "Test", artists: ["Test"], duration: 90)
        player.play(tracks: [track])
        XCTAssertNotNil(checkpoints.load())
        player.fadeOutAndPauseForVideo()
        XCTAssertTrue(player.videoOwnsNowPlaying)
        player.flushCheckpointNow()
        XCTAssertTrue(player.videoOwnsNowPlaying)
        XCTAssertFalse(player.isPlaying)
        XCTAssertFalse(player.isBuffering)
        player.removeFromQueue(at: IndexSet(integer: 0))
        await Task.yield()
        XCTAssertNil(checkpoints.load())
        XCTAssertTrue(store.document.lastQueue.isEmpty)
        XCTAssertNil(player.currentTrack)
        XCTAssertFalse(player.isPlaying)
        player.restoreAudioSessionAfterVideo()
        XCTAssertFalse(player.videoOwnsNowPlaying)
    }

    @MainActor
    func testPauseDuringInterruptionCancelsPendingSkipAndResume() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MusicStore(baseDirectory: dir)
        let player = MusicPlayerCoordinator(keychain: KeychainStore(service: UUID().uuidString),
            store: store, checkpointStore: PlaybackCheckpointStore(fileURL: dir.appendingPathComponent("test.json")))
        let a = MusicTrack(sourceKind: .netease, sourceID: "a", title: "A", artists: [])
        let b = MusicTrack(sourceKind: .netease, sourceID: "b", title: "B", artists: [])
        player.play(tracks: [a, b])
        player.nextTrack()
        player.handleAudioInterruption(type: .began, options: [])
        XCTAssertFalse(player.isBuffering)
        XCTAssertFalse(player.isPlaying)
        player.pause()
        let before = player.playGeneration
        player.handleAudioInterruption(type: .ended, options: [.shouldResume])
        await Task.yield()
        XCTAssertEqual(before, player.playGeneration)
        XCTAssertFalse(player.isPlaying)
    }

    func testResumeDeletionIsScopedToOneShow() {
        let show = UUID().uuidString
        let first = "vod:\(show):0:ep1"
        let other = "vod:\(show)2:0:ep1"
        let store = PlaybackResumeStore.shared
        defer { store.removeHistory(showID: show + "2") }
        store.save(key: first, position: 42, duration: 120, force: true)
        store.save(key: other, position: 30, duration: 120, force: true)
        store.removeHistory(showID: show)
        XCTAssertNil(store.position(for: first))
        XCTAssertEqual(store.position(for: other), 30)
    }

    @MainActor
    func testOfflineIndexFailureCanRecover() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = OfflineDownloadManager(rootDirectory: dir)
        let index = dir.appendingPathComponent("index.json")
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
        manager.persistIndex()
        XCTAssertTrue(manager.indexSaveFailed)
        try FileManager.default.removeItem(at: index)
        manager.persistIndex()
        XCTAssertFalse(manager.indexSaveFailed)
    }

    func testWatchlistMergeAndDeletionRoundTrip() throws {
        let old = DiscoverWatchlistItem(id: "a", title: "Old", addedAt: 2)
        let new = DiscoverWatchlistItem(id: "a", title: "New", addedAt: 5)
        let other = DiscoverWatchlistItem(id: "b", title: "Other", addedAt: 1)
        let local = CinemaStoreDocument(discoverWatchlist: [old, other])
        let remote = CinemaStoreDocument(discoverWatchlist: [new])
        let merged = CinemaBackupCodec.merge(local: local, incoming: remote)
        XCTAssertEqual(merged.discoverWatchlist, [new, other])
        let deleted = CinemaStoreDocument(deletedRecords: DeletedRecordsSnapshot(watchlist: ["a": 6]))
        let saved = try ICloudSyncService.checkedDocument(CinemaBackupCodec.encode(deleted))
        XCTAssertEqual(CinemaBackupCodec.merge(local: saved, incoming: merged).discoverWatchlist, [other])
    }

    func testSyncRejectsUnreadableOrTruncatedDocuments() throws {
        for raw in ["{}", "[]", "{", #"{"subscriptions":[],"history":[],"favorites":[],"discoverWatchlist":[{}]}"#] {
            XCTAssertThrowsError(try ICloudSyncService.checkedDocument(Data(raw.utf8)))
        }
    }

    @MainActor
    func testLocalOnlyDriveIsExcludedAndRetainedAfterSync() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LocalStore(storageDirectory: dir)
        store.setSyncCloudDriveConfigAcrossDevices(false)
        XCTAssertNil(store.documentForExternalSync.cloudDriveConfig)
        let incoming = CinemaStoreDocument(cloudDriveConfig: CloudDriveMountConfig())
        XCTAssertNil(store.externalSnapshot(incoming).cloudDriveConfig)
        store.replaceDocumentAfterSync(incoming)
        XCTAssertFalse(store.cloudDriveConfig.syncConfigAcrossDevices)
    }

    func testDuplicateDriveParametersKeepFirstValue() {
        let token = CloudPanPlayToken.parse("cloudpan://quark?sid=one&sid=two&fid=first&fid=second")
        XCTAssertEqual(token?.shareId, "one")
        XCTAssertEqual(token?.fileId, "first")
    }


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

    /// Pixel-level regression test guaranteeing animated artwork (1:1 & 3:4 preview AND encoded MP4 frame 0)
    /// is NEVER vertically inverted (top red stays red at top; bottom blue stays blue at bottom).
    func testAnimatedArtworkOrientationIsUprightInPreviewAndMP4() async throws {
        #if canImport(UIKit)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format)
        let splitSource = renderer.image { ctx in
            UIColor(red: 0.95, green: 0.08, blue: 0.08, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
            UIColor(red: 0.08, green: 0.12, blue: 0.95, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 0, y: 200, width: 400, height: 200))
        }

        func sampleRGB(_ cgImage: CGImage, xNorm: CGFloat, yNorm: CGFloat) -> (r: Int, g: Int, b: Int) {
            let w = cgImage.width
            let h = cgImage.height
            let px = min(max(0, Int(CGFloat(w) * xNorm)), w - 1)
            let py = min(max(0, Int(CGFloat(h) * yNorm)), h - 1)
            var pixel: [UInt8] = [0, 0, 0, 0]
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            if let ctx = CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                // Draw full image shifted so target (px, py in top-left coords) lands at (0, 0)
                ctx.translateBy(x: CGFloat(-px), y: CGFloat(-(h - 1 - py)))
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
        }

        // 1. Verify 1:1 preview orientation
        let p1 = MusicAnimatedArtworkGenerator.renderPreviewImage(from: splitSource, aspect: .square1x1, isDark: true)
        let cg1 = try XCTUnwrap(p1.cgImage)
        let top1 = sampleRGB(cg1, xNorm: 0.5, yNorm: 0.25)
        let bot1 = sampleRGB(cg1, xNorm: 0.5, yNorm: 0.75)
        XCTAssertGreaterThan(top1.r, top1.b + 60, "1:1 preview top must be red, got \(top1)")
        XCTAssertGreaterThan(bot1.b, bot1.r + 60, "1:1 preview bottom must be blue, got \(bot1)")

        // 2. Verify 3:4 preview orientation (edge-to-edge artwork)
        let p34 = MusicAnimatedArtworkGenerator.renderPreviewImage(from: splitSource, aspect: .tall3x4, isDark: true)
        let cg34 = try XCTUnwrap(p34.cgImage)
        let top34 = sampleRGB(cg34, xNorm: 0.5, yNorm: 0.28)
        let bot34 = sampleRGB(cg34, xNorm: 0.5, yNorm: 0.56)
        XCTAssertGreaterThan(top34.r, top34.b + 50, "3:4 preview top sleeve must be red, got \(top34)")
        XCTAssertGreaterThan(bot34.b, bot34.r + 50, "3:4 preview bottom sleeve must be blue, got \(bot34)")

        let tallKey = "portrait-test-" + UUID().uuidString
        let coldStart = CACurrentMediaTime()
        let encoded = await MusicAnimatedArtworkGenerator.shared.videoURL(
            for: splitSource, cacheKey: tallKey, aspect: .tall3x4, isDark: true)
        let tallURL = try XCTUnwrap(encoded)
        let warmStart = CACurrentMediaTime()
        let cached = await MusicAnimatedArtworkGenerator.shared.videoURL(
            for: splitSource, cacheKey: tallKey, aspect: .tall3x4, isDark: true)
        let warmEnd = CACurrentMediaTime()
        print("Kino MP4 3x4 cold_ms=\((warmStart - coldStart) * 1000) cached_ms=\((warmEnd - warmStart) * 1000)")
        XCTAssertEqual(tallURL, cached)
        let movie = AVURLAsset(url: tallURL)
        let duration = try await movie.load(.duration)
        XCTAssertEqual(duration.seconds, 4, accuracy: 0.05)
        let frames = AVAssetImageGenerator(asset: movie)
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = .zero
        let first = try frames.copyCGImage(at: .zero, actualTime: nil)
        let middle = try frames.copyCGImage(at: CMTime(value: 24, timescale: 24), actualTime: nil)
        XCTAssertEqual(first.width, 600)
        XCTAssertEqual(first.height, 800)
        let top = sampleRGB(first, xNorm: 0.5, yNorm: 0.28)
        let bottom = sampleRGB(first, xNorm: 0.5, yNorm: 0.56)
        XCTAssertGreaterThan(top.r, top.b + 50)
        XCTAssertGreaterThan(bottom.b, bottom.r + 50)
        // Allow for H.264 color conversion while checking the preview against frame zero.
        XCTAssertLessThan(abs(top.r - top34.r), 24)
        XCTAssertLessThan(abs(bottom.b - bot34.b), 24)
        let a = sampleRGB(first, xNorm: 0.1, yNorm: 0.08)
        let b = sampleRGB(middle, xNorm: 0.1, yNorm: 0.08)
        XCTAssertGreaterThan(abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b), 5)

        // 3. Verify non-blocking MP4 video synthesis frame-0 orientation
        let cacheKey = "orientation-test-\(UUID().uuidString)"
        let generated = await MusicAnimatedArtworkGenerator.shared.videoURL(
            for: splitSource,
            cacheKey: cacheKey,
            aspect: .square1x1,
            isDark: true
        )
        do {
            let mp4URL = try XCTUnwrap(generated)
            let asset = AVURLAsset(url: mp4URL)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            let frameCG = try gen.copyCGImage(at: .zero, actualTime: nil)
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            let later = try gen.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 24), actualTime: nil)
            XCTAssertTrue(UIImage(cgImage: frameCG).pngData() != UIImage(cgImage: later).pngData())
            let topV = sampleRGB(frameCG, xNorm: 0.5, yNorm: 0.25)
            let botV = sampleRGB(frameCG, xNorm: 0.5, yNorm: 0.75)
            XCTAssertGreaterThan(topV.r, topV.b + 50, "Encoded MP4 frame 0 top must be red, got \(topV)")
            XCTAssertGreaterThan(botV.b, botV.r + 50, "Encoded MP4 frame 0 bottom must be blue, got \(botV)")
        }
        #endif
    }

    // MARK: - Module 6: Motion, Typography & 5-Tier DiscoverLayoutProfile Tests

    func testKinoMotionReduceMotionAndTypographyClamping() {
        let reduced = KinoMotion.resolve(KinoTheme.Motion.hero, reduceMotion: true)
        XCTAssertEqual(reduced, KinoMotion.reducedFade)

        let normal = KinoMotion.resolve(KinoTheme.Motion.hero, reduceMotion: false)
        XCTAssertEqual(normal, KinoTheme.Motion.hero)

        let base: CGFloat = 16
        let xs = KinoTheme.Typography.scaledSize(base, for: .xSmall)
        let lg = KinoTheme.Typography.scaledSize(base, for: .large)
        let xxxl = KinoTheme.Typography.scaledSize(base, for: .xxxLarge)
        let a11y5 = KinoTheme.Typography.scaledSize(base, for: .accessibility5)
        XCTAssertLessThan(xs, lg)
        XCTAssertGreaterThan(xxxl, lg)
        XCTAssertEqual(a11y5, xxxl, "Accessibility sizes should clamp cleanly to .xxxLarge so card grids never break")
    }

    func testDiscoverLayoutProfileAcrossAllPhoneAndTabletViewports() {
        let cases: [(w: CGFloat, h: CGFloat, reg: Bool, expected: DiscoverLayoutTier)] = [
            (320, 568, false, .compact),
            (375, 667, false, .phone),
            (430, 932, false, .phone),
            (932, 430, true,  .phoneLandscape), // iPhone Pro Max landscape must NOT trigger tablet hero!
            (507, 1024, false, .phone),
            (820, 1180, true, .tablet),
            (1180, 820, true, .tabletWide),
            (1366, 1024, true, .tabletWide)
        ]

        for c in cases {
            let p = DiscoverLayoutProfile.resolve(width: c.w, height: c.h, isRegular: c.reg)
            XCTAssertEqual(p.tier, c.expected, "Viewport \(c.w)x\(c.h) expected \(c.expected) got \(p.tier)")
            XCTAssertLessThanOrEqual(p.heroHeight, c.h * 0.70 + 0.5, "Hero height must never exceed 70% of viewport height (\(c.w)x\(c.h))")
            let tail = p.visiblePostersPerRow - floor(p.visiblePostersPerRow)
            XCTAssertGreaterThanOrEqual(tail, 0.20, "Peek tail too small on \(c.w)x\(c.h): \(tail)")
            XCTAssertLessThanOrEqual(tail, 0.45, "Peek tail too large on \(c.w)x\(c.h): \(tail)")
        }
    }

    // MARK: - Module 7: Background Metal Guard & Root TabBar Visibility Recovery Tests

    func testFluidMeshRenderPolicyBlocksBackgroundMetalSubmission() {
        XCTAssertTrue(
            MusicFluidMeshRenderPolicy.shouldRenderFrame(
                isAppBackgrounded: false,
                isSceneActive: true,
                isApplicationActive: true,
                hasWindow: true
            ),
            "Active foreground MTKView with a window must render"
        )
        XCTAssertFalse(
            MusicFluidMeshRenderPolicy.shouldRenderFrame(
                isAppBackgrounded: true,
                isSceneActive: true,
                isApplicationActive: true,
                hasWindow: true
            ),
            "Backgrounded app must never commit Metal command buffers"
        )
        XCTAssertFalse(
            MusicFluidMeshRenderPolicy.shouldRenderFrame(
                isAppBackgrounded: false,
                isSceneActive: false,
                isApplicationActive: true,
                hasWindow: true
            ),
            "Inactive scene must never commit Metal command buffers"
        )
        XCTAssertFalse(
            MusicFluidMeshRenderPolicy.shouldRenderFrame(
                isAppBackgrounded: false,
                isSceneActive: true,
                isApplicationActive: false,
                hasWindow: true
            ),
            "Non-active UIApplication state must never commit Metal command buffers"
        )
        XCTAssertFalse(
            MusicFluidMeshRenderPolicy.shouldRenderFrame(
                isAppBackgrounded: false,
                isSceneActive: true,
                isApplicationActive: true,
                hasWindow: false
            ),
            "Detached MTKView without window must never commit Metal command buffers"
        )
    }

    func testMusicRhythmEngineBackgroundFlag() {
        let engine = MusicRhythmEngine.shared
        defer { engine.setBackgrounded(false) }

        engine.setBackgrounded(true)
        XCTAssertTrue(engine.isCurrentlyBackgrounded)

        engine.setBackgrounded(false)
        XCTAssertFalse(engine.isCurrentlyBackgrounded)
    }

    @MainActor
    func testRootTabBarVisibilityPerTabAndPlayerDismissRecovery() {
        let suiteName = "com.lgerkino.tests.tabbar.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tabbar-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LocalStore(storageDirectory: tempDir)
        let container = AppContainer(userDefaults: defaults, store: store)

        container.selectTab(.cinema)
        XCTAssertTrue(container.isRootTabBarVisible)

        // Push detail inside Cinema -> bottom dock hides
        container.setTabNavigationDepth(1, for: .cinema)
        XCTAssertFalse(container.isRootTabBarVisible)

        // Switching to WatchNow (depth 0) must keep dock visible
        container.selectTab(.watchNow)
        XCTAssertTrue(container.isRootTabBarVisible)

        // Returning to Cinema with depth 1 hides dock again until Cinema pops to root
        container.selectTab(.cinema)
        XCTAssertFalse(container.isRootTabBarVisible)

        // Popping back to Cinema root immediately restores bottom dock even if legacy counter drifted
        container.pushDetailView()
        container.setTabNavigationDepth(0, for: .cinema)
        XCTAssertTrue(container.isRootTabBarVisible)

        // Presenting and dismissing fullscreen player with stale legacy depth reconciles visibility cleanly
        container.pushDetailView()
        XCTAssertFalse(container.isRootTabBarVisible)
        let req = PlaybackMediaRequest(
            id: "test-video",
            title: "Test Movie",
            url: URL(string: "https://example.com/movie.m3u8")!
        )
        container.presentPlayer(request: req)
        container.activePlaybackRequest = nil
        XCTAssertTrue(
            container.isRootTabBarVisible,
            "Dismissing video player at root tab must always restore bottom menu bar visibility"
        )
    }
}
