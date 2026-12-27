import SwiftUI
import UIKit
import XCTest
@testable import Lgerkino

final class ArtworkLayoutTests: XCTestCase {
    func testArtworkSelectionMatchesOrientationAndFallsBack() {
        let item = DiscoverItem(id: "sample", sourceKind: .tmdb, mediaType: .movie, title: "海风",
                                posterURL: "https://example.invalid/t/p/w342/a.jpg", backdropURL: " wide ")
        XCTAssertEqual(DiscoverHeroPresentation.artwork(item, wide: true), "wide")
        XCTAssertEqual(DiscoverHeroPresentation.artwork(item, wide: false), "https://example.invalid/t/p/w780/a.jpg")
        let noPoster = DiscoverItem(id: "other", sourceKind: .tmdb, mediaType: .movie, title: "海风",
                                    posterURL: " ", backdropURL: "wide")
        XCTAssertEqual(DiscoverHeroPresentation.artwork(noPoster, wide: false), "wide")
    }

    func testNextRailNeverRepeatsCurrentOrDuplicatesSmallCatalogs() {
        for count in 0...10 {
            for index in 0..<max(1, count) {
                let next = DiscoverHeroPresentation.nextIndices(after: index, count: count)
                XCTAssertEqual(Set(next).count, min(3, max(0, count - 1)))
                XCTAssertEqual(Set(next).count, next.count)
                XCTAssertFalse(next.contains(index))
                XCTAssertTrue(next.allSatisfy { (0..<count).contains($0) })
            }
        }
        XCTAssertEqual(DiscoverHeroPresentation.nextIndices(after: 3, count: 4), [0, 1, 2])
    }

    func testLockScreenLoopDoesNotFlashOnRestart() {
        let step = 2 * Double.pi / 96
        let start = MusicAnimatedArtworkGenerator.lightPulse(phase: 0)
        let last = MusicAnimatedArtworkGenerator.lightPulse(phase: 2 * .pi - step)
        XCTAssertEqual(last, MusicAnimatedArtworkGenerator.lightPulse(phase: step), accuracy: 0.0001)
        XCTAssertLessThan(abs(last - start), 0.04)
        XCTAssertEqual(start, 1)
        XCTAssertEqual(MusicAnimatedArtworkGenerator.lightPulse(phase: .pi / 4), 0, accuracy: 0.0001)
    }

    func testMusicArtworkFitsRemainingSpaceWithoutCropping() {
        let portrait = CGSize(width: 900, height: 1200)
        for size in [CGSize(width: 320, height: 548), CGSize(width: 393, height: 760),
                     CGSize(width: 568, height: 300), CGSize(width: 844, height: 354),
                     CGSize(width: 768, height: 1024), CGSize(width: 1194, height: 834)] {
            let layout = MusicCoverLayout(size: size)
            XCTAssertEqual(layout.landscape, size.width > size.height)
            XCTAssertEqual(layout.fullBleed(for: portrait), !layout.landscape)
            XCTAssertFalse(layout.fullBleed(for: .zero))
            XCTAssertGreaterThanOrEqual(layout.consoleWidth, 262)
            XCTAssertLessThanOrEqual(layout.consoleWidth + 2 * layout.inset, size.width)
            let width = layout.landscape ? size.width - 2 * layout.inset - layout.gap - layout.consoleWidth : size.width
            let slot = CGSize(width: width, height: layout.landscape ? size.height : size.height - 330)
            let fit = MusicCoverLayout.sleeve(in: slot, artwork: portrait)
            XCTAssertGreaterThan(fit.width, 100)
            XCTAssertLessThanOrEqual(fit.width, slot.width)
            XCTAssertLessThanOrEqual(fit.height, slot.height)
            XCTAssertEqual(fit.width / fit.height, 0.75, accuracy: 0.001)
        }
        XCTAssertEqual(MusicCoverLayout.sleeve(in: .zero, artwork: nil), .zero)
    }

    // Use a synthetic cover and an isolated store. No account, playback or remote assets are required.
    @MainActor
    func testArtworkPreviews() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = "https://example.invalid/cover/960x960.jpg"
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        func cover(height: CGFloat) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 960, height: height), format: format).image { ctx in
                UIColor(red: 0.15, green: 0.30, blue: 0.36, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 960, height: height))
                UIColor(red: 1, green: 0.76, blue: 0.55, alpha: 1).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: 260, y: 116, width: 440, height: 440))
                for n in 0..<36 {
                    UIColor(white: 1, alpha: 0.46).setStroke()
                    let y = CGFloat(410 + n * 26)
                    let line = UIBezierPath()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addCurve(to: CGPoint(x: 960, y: y - 40), controlPoint1: CGPoint(x: 410, y: y - 280),
                                  controlPoint2: CGPoint(x: 540, y: y + 190))
                    line.lineWidth = 4
                    line.stroke()
                }
            }
        }
        let image = cover(height: 960)
        KinoImageCache.shared.storeDecodedImage(image, for: url, maxPixelSize: 240)
        KinoImageCache.shared.storeDecodedImage(image, for: url)
        let lockScreen = MusicAnimatedArtworkGenerator.renderPreviewImage(from: image, aspect: .tall3x4, isDark: true)
        let lockPreview = XCTAttachment(image: lockScreen, quality: .original)
        lockPreview.name = "artwork-lock"
        lockPreview.lifetime = .keepAlways
        add(lockPreview)
        let items = (0..<3).map { i in
            DiscoverItem(id: "item-\(i)", sourceKind: .tmdb, mediaType: .movie, title: i == 0 ? "穿过山海，去看下一场日落" : "北方以北",
                         year: 2026, posterURL: url, genres: ["剧情", "旅行"])
        }
        let profile = DiscoverLayoutProfile.resolve(width: 320, height: 568)
        let carousel = DiscoverCinemaHeroCarousel(
            items: items, selectedIndex: .constant(0), viewportWidth: 320, isRegularLayout: false,
            glassTheme: .daylight, accentColor: .orange, profile: profile, isWatchlisted: { _ in true },
            onToggleWatchlist: { _ in }, onSelect: { _ in }
        )
        try await capture(carousel.environment(\.kinoArtworkMotion, true).background(Color.white), width: 320, height: 380, name: "hero")
        let tablet = DiscoverTabletHeroBannerStage(
            items: Array(items.prefix(2)), selectedIndex: .constant(0),
            profile: .resolve(width: 1024, height: 768, isRegular: true),
            glassTheme: .obsidian, accentColor: .orange, isWatchlisted: { _ in false },
            onSelect: { _ in }, onToggleWatchlist: { _ in }
        )
        try await capture(tablet.background(Color.black), width: 1024, height: 380, name: "tablet")

        let store = MusicStore(baseDirectory: dir)
        store.updateConfig { $0.fullScreenDynamicCover = true }
        @MainActor
        func makePlayer(for url: String, id: String) -> MusicPlayerView {
            let track = MusicTrack(sourceKind: .netease, sourceID: id, title: "海风与日落 · 夏日漫游特别现场版",
                                   artists: ["海岸线"], album: "傍晚六点", duration: 246, artworkURL: url)
            let checkpoints = PlaybackCheckpointStore(fileURL: dir.appendingPathComponent(id + ".json"))
            checkpoints.saveSync(PlaybackCheckpoint(queue: [track], currentTrackID: track.id, currentIndex: 0,
                positionSeconds: 64, durationSeconds: 246, playbackMode: .listLoop, isPrivateFM: false, lyricOffset: 0))
            let coordinator = MusicPlayerCoordinator(keychain: KeychainStore(service: "layout-\(UUID().uuidString)"),
                                                     store: store, checkpointStore: checkpoints)
            return MusicPlayerView(coordinator: coordinator, palette: MusicCanvasPalette(isDark: true),
                                   onOpenDrawer: {}, onOpenPlaylist: {}, onOpenDiscover: {})
        }
        let player = makePlayer(for: url, id: "fixture")
        try await capture(player, width: 320, height: 548, name: "compact")
        try await capture(player, width: 568, height: 300, name: "landscape")
        try await capture(player, width: 393, height: 760, name: "portrait")
        let tallURL = "https://example.invalid/cover/960x1280.jpg"
        KinoImageCache.shared.storeDecodedImage(cover(height: 1280), for: tallURL)
        try await capture(makePlayer(for: tallURL, id: "tall"), width: 393, height: 760, name: "tall")
    }

    @MainActor
    private func capture<Content: View>(_ content: Content, width: CGFloat, height: CGFloat, name: String) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let host = UIHostingController(rootView: content.frame(width: width, height: height).ignoresSafeArea())
        root.addChild(host)
        let view = try XCTUnwrap(host.view)
        view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        root.view.addSubview(view)
        host.didMove(toParent: root)
        view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 650_000_000)
        view.layoutIfNeeded()
        let rect = CGRect(x: (view.bounds.width - width) / 2, y: (view.bounds.height - height) / 2,
                          width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let result = UIGraphicsImageRenderer(size: rect.size, format: format).image { ctx in
            ctx.cgContext.translateBy(x: -rect.minX, y: -rect.minY)
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: result, quality: .original)
        attachment.name = "artwork-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(view.bounds.size, rect.size)
        XCTAssertEqual(result.size, rect.size)
    }
}
