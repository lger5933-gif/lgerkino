import Combine
import CoreGraphics
#if canImport(UIKit)
import UIKit
#endif
import XCTest
@testable import Lgerkino

final class Phase10LiquidGlassAndPainterTests: XCTestCase {
    func testTransparencyPreferencePrecedesNativeGlass() {
        XCTAssertEqual(KinoGlassRole.materialPath(solid: true, native: true), .solid)
        XCTAssertEqual(KinoGlassRole.materialPath(solid: true, native: false), .solid)
        XCTAssertEqual(KinoGlassRole.materialPath(solid: false, native: true), .native)
        XCTAssertEqual(KinoGlassRole.materialPath(solid: false, native: false), .legacy)
    }


    // MARK: - KinoCoverPainter Color Binning & Luminance Threshold

    func testExtractDominantColorFiltersWhiteSubtitlesAndBlackBars() throws {
        // Construct a 48x72 synthetic image:
        // - Top & bottom 6px black letterbox bars
        // - Lower-middle white subtitle stripe
        // - Rich mint-green (#58D6A2) primary canvas
        let width = 48
        let height = 72
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            XCTFail("Failed to allocate CGContext")
            return
        }

        // Fill base mint green
        ctx.setFillColor(red: 0.34, green: 0.84, blue: 0.63, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Black letterbox bar at bottom
        ctx.setFillColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: 8))

        // Pure white subtitle stripe in lower half
        ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        ctx.fill(CGRect(x: 4, y: 12, width: width - 8, height: 6))

        guard let cgImage = ctx.makeImage() else {
            XCTFail("Failed to create synthetic CGImage")
            return
        }

        let extracted = KinoCoverPainter.extractDominantColor(from: cgImage)
        XCTAssertGreaterThan(extracted.green, extracted.red, "Mint green channel should dominate red")
        XCTAssertGreaterThan(extracted.green, 0.55, "White/black bars must not wash out mint green")
        // Luminance of (0.34, 0.84, 0.63) is ~0.718 >= 0.58 -> light canvas (isDark == false)
        XCTAssertFalse(extracted.isDark, "Bright mint canvas should flip to dark ink (isDark == false)")
    }

    func testLuminanceThresholdDarkVsLight() throws {
        // Deep navy (#141E38) -> isDark == true
        let darkImg = try makeSolidImage(red: 0.08, green: 0.12, blue: 0.22)
        let darkResult = KinoCoverPainter.extractDominantColor(from: darkImg)
        XCTAssertTrue(darkResult.isDark)

        // Bright sky pastel (#99D6F2) -> isDark == false
        let lightImg = try makeSolidImage(red: 0.60, green: 0.84, blue: 0.95)
        let lightResult = KinoCoverPainter.extractDominantColor(from: lightImg)
        XCTAssertFalse(lightResult.isDark)
    }

    func testRenderBlurredMeltProducesValidImage() throws {
        let img = try makeSolidImage(red: 0.20, green: 0.45, blue: 0.72, width: 120, height: 180)
        let painted = KinoCoverPainter.renderBlurredMelt(cgImage: img, maxPixelDimension: 180)
        XCTAssertNotNil(painted)
        XCTAssertEqual(painted?.image.width, 120)
        XCTAssertEqual(painted?.image.height, 180)
    }

    @MainActor
    func testHeroScrollBoxHeaderThresholdFlipsOnlyAtBoundary() {
        let box = KinoHeroScrollBox()
        var changeCount = 0
        let cancellable = box.headerThreshold.$isScrolledPastHero.dropFirst().sink { _ in
            changeCount += 1
        }
        defer { cancellable.cancel() }

        // Initial rest + intermediate hero scrolling should NOT trigger floating top bar updates.
        box.model.updateFromScroll(rawOffset: 0, stageHeight: 500)
        box.model.updateFromScroll(rawOffset: -120, stageHeight: 500)
        box.model.updateFromScroll(rawOffset: -300, stageHeight: 500)
        XCTAssertFalse(box.headerThreshold.isScrolledPastHero)
        XCTAssertEqual(changeCount, 0)

        // Crossing past -(500 - 104) = -396 flips threshold exactly once, and further deep scrolling emits 0 updates.
        box.model.updateFromScroll(rawOffset: -410, stageHeight: 500)
        box.model.updateFromScroll(rawOffset: -900, stageHeight: 500)
        box.model.updateFromScroll(rawOffset: -1800, stageHeight: 500)
        XCTAssertTrue(box.headerThreshold.isScrolledPastHero)
        XCTAssertEqual(changeCount, 1)

        // Scrolling back above the hero boundary flips back once.
        box.model.updateFromScroll(rawOffset: -100, stageHeight: 500)
        XCTAssertFalse(box.headerThreshold.isScrolledPastHero)
        XCTAssertEqual(changeCount, 2)
    }

    // MARK: - WatchNow Cross-Source Merging & Sorting

    func testWatchNowAggregatorMergesAndSortsCrossSourceHistory() {
        let vodOlder = WatchHistoryItem(
            id: "s1:100",
            siteId: "s1",
            siteName: "玩偶哥哥",
            vodId: "100",
            vodName: "黑袍纠察队",
            vodPic: "https://example.com/1.jpg",
            routeName: "夸克",
            routeIndex: 0,
            episodeName: "第 3 集",
            episodeIndex: 2,
            position: 497,
            duration: 3000,
            updatedAt: 1_700_000_100_000
        )

        let vodFinished = WatchHistoryItem(
            id: "s1:101",
            siteId: "s1",
            siteName: "玩偶哥哥",
            vodId: "101",
            vodName: "已看完电影",
            vodPic: "https://example.com/2.jpg",
            routeName: "夸克",
            routeIndex: 0,
            episodeName: "正片",
            episodeIndex: 0,
            position: 5700,
            duration: 6000,
            updatedAt: 1_700_000_500_000
        )

        let biliNewest = BiliVideoCard(
            bvid: "BV1xx411c7mD",
            aid: 12345,
            cid: 67890,
            title: "野钓大物实录",
            cover: "https://example.com/bili.jpg",
            durationSeconds: 3002,
            authorName: "探钓山河",
            pubDate: 1_700_000_300,
            progressSeconds: 500
        )

        let merged = WatchNowAggregator.mergeUpNext(
            vodHistory: [vodOlder, vodFinished],
            biliHistory: [biliNewest],
            limit: 5
        )

        XCTAssertEqual(merged.count, 2, "Finished item (>=95%) should be excluded from Up Next")
        XCTAssertEqual(merged[0].kind, .bilibili)
        XCTAssertEqual(merged[0].title, "野钓大物实录")
        XCTAssertEqual(merged[1].kind, .vod)
        XCTAssertEqual(merged[1].resumeTimeText, "续播 08:17")
    }

    // MARK: - AppContainer Accent Palette & Dock Tabs Persistence

    @MainActor
    func testAppContainerPersistsAccentPaletteAndCustomDockTabs() {
        let suiteName = "com.lgerkino.tests.phase10.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let container = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(container.accentPalette, .terracotta)
        XCTAssertEqual(container.dockTabs, AppTab.defaultDockTabs)

        container.accentPalette = .ocean
        container.replaceDockSlot(at: 1, with: .bilibili)

        let reloaded = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(reloaded.accentPalette, .ocean)
        XCTAssertEqual(reloaded.dockTabs[1], .bilibili)
    }

    @MainActor
    func testAppContainerPersistsStartupTabAndLaunchesIntoSelectedPage() {
        let suiteName = "com.lgerkino.tests.startupTab.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(Set(AppTab.startupTabOptions), Set(AppTab.cinemaTabs))
        XCTAssertEqual(AppTab.startupTabOptions.count, AppTab.cinemaTabs.count)
        XCTAssertFalse(AppTab.startupTabOptions.contains(.music))
        XCTAssertFalse(AppTab.defaultDockTabs.contains(.music))
        XCTAssertTrue(AppTab.startupTabOptions.contains(.discover))
        XCTAssertTrue(AppTab.startupTabOptions.contains(.live))

        let initial = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(initial.appMode, .cinema)
        XCTAssertEqual(initial.startupTab, .watchNow)
        XCTAssertEqual(initial.selectedTab, .watchNow)

        initial.setStartupTab(.discover)
        let relaunchedDiscover = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(relaunchedDiscover.startupTab, .discover)
        XCTAssertEqual(relaunchedDiscover.selectedTab, .discover)

        relaunchedDiscover.setStartupTab(.live)
        let relaunchedLive = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(relaunchedLive.startupTab, .live)
        XCTAssertEqual(relaunchedLive.selectedTab, .live)

        // Switching to isolated Music mode persists across relaunch as the default software.
        relaunchedLive.enterMusicMode()
        XCTAssertEqual(relaunchedLive.appMode, .music)
        let relaunchedMusic = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(relaunchedMusic.appMode, .music)
        XCTAssertNotEqual(relaunchedMusic.selectedTab, .music)

        // Switching back to Cinema mode persists Cinema as the default software.
        relaunchedMusic.enterCinemaMode()
        let relaunchedCinema = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(relaunchedCinema.appMode, .cinema)
        XCTAssertEqual(relaunchedCinema.selectedTab, .live)
    }

    @MainActor
    func testOrientationManagerLocksPhonePortraitOnExitWithoutBounce() {
        #if canImport(UIKit)
        XCTAssertEqual(OrientationManager.defaultAppMask(isPad: false), .portrait)
        XCTAssertEqual(OrientationManager.defaultAppMask(isPad: true), .all)
        XCTAssertEqual(OrientationManager.playerFlexibleMask(isPad: false), .allButUpsideDown)
        XCTAssertEqual(OrientationManager.playerFlexibleMask(isPad: true), .all)
        #endif

        let manager = OrientationManager.shared
        manager.enterPlayerOrientation()
        XCTAssertTrue(manager.isInPlayer)
        XCTAssertFalse(manager.isLandscapeLocked)
        #if canImport(UIKit)
        XCTAssertEqual(manager.supportedMask, OrientationManager.currentPlayerFlexibleMask)
        #endif

        manager.toggleOrientation(currentlyLandscape: false)
        XCTAssertTrue(manager.isLandscapeLocked)

        manager.exitPlayerOrientation()
        XCTAssertFalse(manager.isInPlayer)
        XCTAssertFalse(manager.isLandscapeLocked)
        #if canImport(UIKit)
        XCTAssertEqual(manager.supportedMask, OrientationManager.currentDefaultAppMask)
        #endif

        // Second call (e.g. from .onDisappear after onClose) must remain an idempotent no-op.
        manager.exitPlayerOrientation()
        XCTAssertFalse(manager.isInPlayer)
        XCTAssertFalse(manager.isLandscapeLocked)
        #if canImport(UIKit)
        XCTAssertEqual(manager.supportedMask, OrientationManager.currentDefaultAppMask)
        #endif
    }

    func testProMotionRatePolicyDrivesReal120HzAndThrottlesSafely() {
        let browsing120 = ProMotionRatePolicy.resolveRange(
            screenMaxFPS: 120,
            proMotionEnabled: true,
            isPlaybackActive: false,
            isInterpolating60FPS: false,
            thermalState: .nominal,
            isLowPowerMode: false
        )
        // Smart LTPO browsing: allows 24Hz standby while ramping up to full 120Hz on touch/scroll
        XCTAssertEqual(browsing120, ProMotionFrameRateSpec(minimum: 24, maximum: 120, preferred: 120))

        let playback120 = ProMotionRatePolicy.resolveRange(
            screenMaxFPS: 120,
            proMotionEnabled: true,
            isPlaybackActive: true,
            isInterpolating60FPS: true,
            thermalState: .fair,
            isLowPowerMode: false
        )
        XCTAssertEqual(playback120, ProMotionFrameRateSpec(minimum: 60, maximum: 120, preferred: 120))

        let lowPower = ProMotionRatePolicy.resolveRange(
            screenMaxFPS: 120,
            proMotionEnabled: true,
            isPlaybackActive: true,
            isInterpolating60FPS: true,
            thermalState: .nominal,
            isLowPowerMode: true
        )
        XCTAssertEqual(lowPower.preferred, 60)

        let thermalSerious = ProMotionRatePolicy.resolveRange(
            screenMaxFPS: 120,
            proMotionEnabled: true,
            isPlaybackActive: false,
            isInterpolating60FPS: false,
            thermalState: .serious,
            isLowPowerMode: false
        )
        XCTAssertEqual(thermalSerious.maximum, 60)

        let panel60 = ProMotionRatePolicy.resolveRange(
            screenMaxFPS: 60,
            proMotionEnabled: true,
            isPlaybackActive: false,
            isInterpolating60FPS: false,
            thermalState: .nominal,
            isLowPowerMode: false
        )
        XCTAssertEqual(panel60.preferred, 60)
    }

    func testVideoFrameRateGridAndHDRStrengthAndSmoothingLimits() {
        // 60Hz / 59.94Hz grid cadence matching tvbox-silicon
        XCTAssertEqual(VideoFrameRateGrid.outputRate(forSourceFPS: 24.0), 60.0, accuracy: 0.001)
        XCTAssertEqual(VideoFrameRateGrid.outputRate(forSourceFPS: 24_000.0 / 1001.0), 60_000.0 / 1001.0, accuracy: 0.001)
        XCTAssertEqual(VideoFrameRateGrid.outputRate(forSourceFPS: 30_000.0 / 1001.0), 60_000.0 / 1001.0, accuracy: 0.001)

        // Smoothability skips 30fps at 2x (already 60fps on screen)
        XCTAssertTrue(VideoFrameRateGrid.isSmoothable(sourceInterval: 1.0 / 24.0, playbackRate: 1.0))
        XCTAssertTrue(VideoFrameRateGrid.isSmoothable(sourceInterval: 1.0 / 30.0, playbackRate: 1.0))
        XCTAssertFalse(VideoFrameRateGrid.isSmoothable(sourceInterval: 1.0 / 30.0, playbackRate: 2.0))
        XCTAssertFalse(VideoFrameRateGrid.isSmoothable(sourceInterval: 1.0 / 60.0, playbackRate: 1.0))

        // 30fps -> 60fps produces exact midpoint phase 0.5 plus endpoint phase 1.0
        let slots30 = VideoFrameRateGrid.computeSlots(start: 0.0, end: 1.0 / 30.0, origin: 0.0, outputRate: 60.0)
        XCTAssertEqual(slots30.count, 2)
        XCTAssertEqual(slots30[0].phase, 0.5, accuracy: 0.01)
        XCTAssertEqual(slots30[1].phase, 1.0, accuracy: 0.01)

        // BT.2408 SDR -> HLG HDR strength curve preserves midtones below knee (0.3) and lifts peak white cleanly
        XCTAssertEqual(VideoHDRStrength.low.target(0.3), VideoHDRStrength.high.target(0.3), accuracy: 0.0001)
        XCTAssertLessThan(VideoHDRStrength.low.peakNits, VideoHDRStrength.medium.peakNits)
        XCTAssertLessThan(VideoHDRStrength.medium.peakNits, VideoHDRStrength.high.peakNits)

        // SmoothingLimits adaptive budget downgrade 720p -> 540p -> off
        var limits = VideoSmoothingLimits()
        XCTAssertEqual(limits.budget(pixels: 1920 * 1080, now: 100), VideoSmoothingLimits.full)
        limits.tooSlow(pixels: 1920 * 1080, budget: VideoSmoothingLimits.full, now: 100)
        XCTAssertEqual(limits.budget(pixels: 1920 * 1080, now: 110), VideoSmoothingLimits.reduced)
        limits.tooSlow(pixels: 1920 * 1080, budget: VideoSmoothingLimits.reduced, now: 120)
        XCTAssertNil(limits.budget(pixels: 1920 * 1080, now: 130))
        XCTAssertEqual(limits.budget(pixels: 1920 * 1080, now: 2000), VideoSmoothingLimits.full)

        // EnhancementHealth per-system failure & recovery tracking
        var health = VideoEnhancementHealth(system: "iOS 26.0")
        XCTAssertTrue(health.usable(.smooth))
        XCTAssertFalse(health.failedAtOnce("smooth 1280x720", kind: .smooth))
        XCTAssertTrue(health.refused("smooth 1280x720", kind: .smooth))
        XCTAssertFalse(health.failedAtOnce("smooth 960x540", kind: .smooth))
        XCTAssertTrue(health.failedAtOnce("smooth 640x360", kind: .smooth))
        XCTAssertFalse(health.usable(.smooth))
    }

    @MainActor
    func testAppContainerPersistsEnhancementAndProMotionPreferences() {
        let suiteName = "com.lgerkino.tests.enhancement.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let initial = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertTrue(initial.proMotion120HzEnabled)
        XCTAssertFalse(initial.smartFrameInterpolation60FPS)
        XCTAssertFalse(initial.nativeQualityEnhancement)
        XCTAssertFalse(initial.sdrToHDREnabled)
        XCTAssertEqual(initial.hdrEnhancementStrength, .medium)

        initial.smartFrameInterpolation60FPS = true
        initial.nativeQualityEnhancement = true
        initial.sdrToHDREnabled = true
        initial.hdrEnhancementStrength = .high
        initial.proMotion120HzEnabled = false

        let reloaded = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertFalse(reloaded.proMotion120HzEnabled)
        XCTAssertTrue(reloaded.smartFrameInterpolation60FPS)
        XCTAssertTrue(reloaded.nativeQualityEnhancement)
        XCTAssertTrue(reloaded.sdrToHDREnabled)
        XCTAssertEqual(reloaded.hdrEnhancementStrength, .high)
        XCTAssertEqual(reloaded.videoEnhancementConfig.hdrStrength, .high)
    }

    @MainActor
    func testMusicDynamicCoverConfigAndPreviewRenderer() throws {
        XCTAssertTrue(MusicCustomizationConfig.default.drawerTools.contains(where: { $0.kind == .dynamicCover }))
        XCTAssertFalse(MusicCustomizationConfig.default.isFullScreenDynamicCoverEnabled)

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-music-dyn-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = MusicStore(baseDirectory: tmpDir)
        XCTAssertFalse(store.config.isFullScreenDynamicCoverEnabled)
        store.toggleFullScreenDynamicCover()
        XCTAssertTrue(store.config.isFullScreenDynamicCoverEnabled)
        store.toggleFullScreenDynamicCover()
        XCTAssertFalse(store.config.isFullScreenDynamicCoverEnabled)

        #if canImport(UIKit)
        let cg = try makeSolidImage(red: 0.72, green: 0.30, blue: 0.22, width: 120, height: 120)
        let src = UIImage(cgImage: cg)
        let square = MusicAnimatedArtworkGenerator.renderPreviewImage(from: src, aspect: .square1x1, isDark: false)
        let tall = MusicAnimatedArtworkGenerator.renderPreviewImage(from: src, aspect: .tall3x4, isDark: true)
        XCTAssertEqual(Int(square.size.width), 640)
        XCTAssertEqual(Int(square.size.height), 640)
        XCTAssertEqual(Int(tall.size.width), 600)
        XCTAssertEqual(Int(tall.size.height), 800)
        #endif
    }

    // MARK: - Helpers

    private func makeSolidImage(
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat,
        width: Int = 36,
        height: Int = 54
    ) throws -> CGImage {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        )
        ctx.setFillColor(red: red, green: green, blue: blue, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(ctx.makeImage())
    }
}
