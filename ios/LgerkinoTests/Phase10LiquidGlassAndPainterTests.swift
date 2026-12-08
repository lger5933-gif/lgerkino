import CoreGraphics
import XCTest
@testable import Lgerkino

final class Phase10LiquidGlassAndPainterTests: XCTestCase {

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
            position: 5900,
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

        XCTAssertEqual(merged.count, 2, "Finished item (>=96%) should be excluded from Up Next")
        XCTAssertEqual(merged[0].kind, .bilibili)
        XCTAssertEqual(merged[0].title, "野钓大物实录")
        XCTAssertEqual(merged[1].kind, .vod)
        XCTAssertEqual(merged[1].resumeTimeText, "从 08:17 继续播放")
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
        XCTAssertEqual(container.accentPalette, .rosePink)
        XCTAssertEqual(container.dockTabs, AppTab.defaultDockTabs)

        container.accentPalette = .ocean
        container.replaceDockSlot(at: 1, with: .bilibili)

        let reloaded = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(reloaded.accentPalette, .ocean)
        XCTAssertEqual(reloaded.dockTabs[1], .bilibili)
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
