import MediaPlayer
import MetalKit
import SwiftUI
import UIKit
import XCTest
@testable import Lgerkino

final class ArtworkLayoutTests: XCTestCase {
    @MainActor
    func testCinemaRestorationMetricsAndMark() throws {
        let mark = try XCTUnwrap(UIImage(named: "KinoMark"))
        XCTAssertEqual(mark.size.width, mark.size.height)
        for width: CGFloat in [1194, 1366] {
            let available = width - KinoLayoutMetrics.sidebarWidth(windowWidth: width, compact: false)
            let layout = DiscoverLayoutProfile.resolve(width: available, height: 820, isRegular: true)
            XCTAssertEqual(layout.maxContentWidth, available, accuracy: 1)
            XCTAssertGreaterThan(layout.maxContentWidth, 800)
        }
    }

    func testEmulsionShaderIsBundled() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let library = try XCTUnwrap(device.makeDefaultLibrary())
        XCTAssertTrue(library.functionNames.contains("kinoEmulsion"))
        XCTAssertTrue(library.functionNames.contains("kinoPosterLight"))
    }

    func testPanelTravelAndInterruptedCompletion() {
        XCTAssertEqual(MusicPanelGesture.progress(-1, 600), 0)
        XCTAssertEqual(MusicPanelGesture.progress(300, 600), 0.5)
        XCTAssertEqual(MusicPanelGesture.progress(800, 600), 1)
        XCTAssertFalse(MusicPanelGesture.acceptsEndpoint(1, target: 0))
        XCTAssertFalse(MusicPanelGesture.acceptsEndpoint(0, target: 0.3))
        XCTAssertTrue(MusicPanelGesture.acceptsEndpoint(1, target: 1))
    }

    @MainActor
    func testLyricSlotKeepsHeightThroughTrackChanges() {
        let clock = MusicPlaybackClock()
        let lyrics = MusicLyricDocument(lines: [
            MusicLyricLine(startTime: 0, text: "First line", translation: "第一行"),
            MusicLyricLine(startTime: 3, text: "Second line"),
            MusicLyricLine(startTime: 6, text: "Third line")
        ], hasWordTiming: false, hasTranslation: true)
        for height: CGFloat in [56, 80, 140] {
            for doc in [MusicLyricDocument.empty, lyrics, .empty] {
                clock.lyricCursor.configure(doc, offset: 0, time: clock.effectiveTime)
                let slot = FloatingLyricWhisperView(
                    lyrics: doc, cursor: clock.lyricCursor,
                    palette: MusicCanvasPalette(isDark: true), stageHeight: height, onTap: {}
                )
                let host = UIHostingController(rootView: slot)
                let size = host.sizeThatFits(in: CGSize(width: 320, height: 480))
                XCTAssertEqual(size.height, height, accuracy: 0.5)
            }
        }
    }

    @MainActor
    func testBufferingDoesNotReplaceMetalBackdrop() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device on this simulator")
        }
        let library = try XCTUnwrap(device.makeDefaultLibrary())
        XCTAssertNotNil(library.makeFunction(name: "fluid_mesh_vertex"))
        XCTAssertNotNil(library.makeFunction(name: "fluid_mesh_fragment"))
        let gyro = FluidCoverGyroObserver()
        func backdrop(_ playing: Bool, active: Bool = true) -> MusicFluidMeshBackdropView {
            MusicFluidMeshBackdropView(colors: .obsidianCinemaFallback,
                                       motionEnabled: true, isPlaying: playing, isSceneActive: active, gyro: gyro)
        }
        func metalView(_ view: UIView) -> MTKView? {
            if let metal = view as? MTKView { return metal }
            for child in view.subviews {
                if let metal = metalView(child) { return metal }
            }
            return nil
        }
        let host = UIHostingController(rootView: backdrop(true))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        for _ in 0..<50 {
            if metalView(host.view)?.window === window { break }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        let original = try XCTUnwrap(metalView(host.view))
        host.rootView = backdrop(true, active: false)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(metalView(host.view) === original)
        XCTAssertTrue(original.isPaused)
        host.rootView = backdrop(true)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(metalView(host.view) === original)
        XCTAssertFalse(original.isPaused)
        for playing in [false, true, false, true] {
            host.rootView = backdrop(playing)
            try await Task.sleep(nanoseconds: 120_000_000)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            XCTAssertTrue(metalView(host.view) === original)
            XCTAssertTrue(original.window === window)
        }
    }

    func testGlassSegmentDragStaysInsideAndMirrorsInRTL() {
        typealias Rail = KinoGlassSegments<Int, Text>
        XCTAssertEqual(Rail.index(at: -12, width: 300, count: 3, rtl: false), 0)
        XCTAssertEqual(Rail.index(at: 120, width: 300, count: 3, rtl: false), 1)
        XCTAssertEqual(Rail.index(at: 300, width: 300, count: 3, rtl: false), 2)
        XCTAssertEqual(Rail.index(at: 302, width: 300, count: 3, rtl: true), 0)
        XCTAssertNil(Rail.index(at: 3, width: 0, count: 3, rtl: false))
        XCTAssertNil(Rail.index(at: .nan, width: 300, count: 3, rtl: false))
    }

    func testDockDragClampsToVisibleSlots() {
        for width: CGFloat in [288, 343, 361, 420] {
            for count in 4...5 {
                for index in 0..<count {
                    let center = 6 + (CGFloat(index) + 0.5) * (width - 12) / CGFloat(count)
                    XCTAssertEqual(KinoLayoutMetrics.dockIndex(x: center, width: width, count: count), index)
                }
                XCTAssertEqual(KinoLayoutMetrics.dockIndex(x: -50, width: width, count: count), 0)
                XCTAssertEqual(KinoLayoutMetrics.dockIndex(x: width + 10, width: width, count: count), count - 1)
            }
        }
        XCTAssertNil(KinoLayoutMetrics.dockIndex(x: 4, width: 0, count: 5))
        XCTAssertNil(KinoLayoutMetrics.dockIndex(x: 4, width: 288, count: 0))
        XCTAssertNil(KinoLayoutMetrics.dockIndex(x: .nan, width: 288, count: 4))
    }

    func testAccentTextContrastOnEditorialSurfaces() {
        func luminance(_ rgb: UInt32) -> Double {
            func linear(_ channel: UInt32) -> Double {
                let c = Double(channel & 255) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
        }
        for palette in KinoAccentPalette.allCases {
            let paper = luminance(EditorialPalette.lightCanvasHex)
            let dark = luminance(EditorialPalette.darkElevatedHex)
            XCTAssertGreaterThanOrEqual((paper + 0.05) / (luminance(palette.paperInkHex) + 0.05), 4.5, palette.rawValue)
            XCTAssertGreaterThanOrEqual((luminance(palette.darkInkHex) + 0.05) / (dark + 0.05), 4.5, palette.rawValue)
        }
    }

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
        XCTAssertEqual(MusicAnimatedArtworkGenerator.lightPulse(phase: .pi / 2), 0, accuracy: 0.0001)
    }

    func testPanoramaCoversTheTabletAndKeepsPortraitSubject() {
        let square = CGSize(width: 1024, height: 1024)
        for size in [CGSize(width: 1024, height: 768), CGSize(width: 1180, height: 820), CGSize(width: 1366, height: 1024)] {
            let layout = MusicCoverLayout(size: size)
            XCTAssertTrue(layout.panoramic)
            let plate = MusicPosterLayout.plate(in: size, art: square, panoramic: layout.panoramic)
            XCTAssertEqual(plate.height, size.height)
            XCTAssertGreaterThan(plate.width, size.width - layout.inset - layout.consoleWidth)
            XCTAssertLessThan(plate.width / 2, size.width - layout.inset - layout.consoleWidth)
        }
        let phone = CGSize(width: 393, height: 760)
        let plate = MusicPosterLayout.plate(in: phone, art: square, panoramic: false)
        XCTAssertEqual(plate.width, phone.width)
        XCTAssertLessThan(plate.height / plate.width, 1.25)
    }

    func testPosterMotionStartsImmediatelyAndWrapsWithoutEdges() {
        let first = MusicPosterPose(phase: 0)
        let second = MusicPosterPose(phase: 2 * .pi / 96)
        XCTAssertGreaterThan(second.push, first.push)
        XCTAssertGreaterThan(second.light, first.light)
        let last = MusicPosterPose(phase: 2 * .pi)
        XCTAssertEqual(first.x, last.x, accuracy: 0.000001)
        XCTAssertEqual(first.y, last.y, accuracy: 0.000001)
        XCTAssertEqual(first.push, last.push, accuracy: 0.000001)
        XCTAssertEqual(first.light, last.light, accuracy: 0.000001)
        for frame in 0..<96 {
            let pose = MusicPosterPose(phase: 2 * .pi * Double(frame) / 96)
            XCTAssertLessThan(max(abs(pose.x), abs(pose.y)), pose.push / 2)
        }
    }

    func testTallPosterDoesNotStretchLastScanline() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600), format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 277, y: 597, width: 46, height: 3))
        }
        let preview = MusicAnimatedArtworkGenerator.renderPreviewImage(from: source, aspect: .tall3x4, isDark: true)
        let stripe = try XCTUnwrap(preview.cgImage?.cropping(to: CGRect(x: 278, y: 743, width: 44, height: 16)))
        let sample = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
            bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        sample.draw(stripe, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let intensity = try XCTUnwrap(sample.data).assumingMemoryBound(to: UInt8.self).pointee
        XCTAssertLessThan(intensity, 48)
    }

    func testJacketDepthMirrorsAndReturnsFlush() {
        for i in 0...100 {
            let p = CGFloat(i) / 100
            let left = MusicJacketPose(position: -p, side: 320, reduced: false)
            let right = MusicJacketPose(position: p, side: 320, reduced: false)
            XCTAssertEqual(left.spine, -right.spine)
            XCTAssertEqual(left.turn, -right.turn)
            XCTAssertEqual(left.scale, right.scale)
            XCTAssertGreaterThanOrEqual(left.opacity, 0.67)
        }
        for pose in [MusicJacketPose(position: 0, side: 320, reduced: false),
                     MusicJacketPose(position: 1, side: 320, reduced: true)] {
            XCTAssertEqual(pose.scale, 1)
            XCTAssertEqual(pose.spine, 0)
            XCTAssertEqual(pose.turn, 0)
            XCTAssertEqual(pose.opacity, 1)
        }
    }

    @MainActor
    func testLockHandlersAvailableBeforeEncodingAndAfterRapidReplacement() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("iOS 26 animated artwork") }
        let lock = MusicLockScreenArtwork()
        let shapes: [MusicAnimatedArtworkAspect] = [.tall3x4, .square1x1]
        func makePoster(_ color: UIColor) -> MusicPoster {
            let rect = CGRect(x: 0, y: 0, width: 92, height: 92)
            let source = UIGraphicsImageRenderer(size: rect.size).image { ctx in
                color.setFill()
                ctx.fill(rect)
            }
            return MusicPoster(image: source, dark: true, aspects: shapes)
        }
        let first = makePoster(.red)
        let second = makePoster(.blue)
        let tall = MPNowPlayingInfoProperty3x4AnimatedArtwork
        let square = MPNowPlayingInfoProperty1x1AnimatedArtwork
        var previous: MPMediaItemAnimatedArtwork?
        for poster in [first, second, first] {
            lock.install(poster, aspects: shapes)
            var info: [String: Any] = [:]
            lock.apply(to: &info)
            let portrait = try XCTUnwrap(info[tall] as? MPMediaItemAnimatedArtwork)
            XCTAssertFalse(previous === portrait)
            previous = portrait
            XCTAssertNotNil(info[square])
            lock.install(poster, aspects: shapes)
            var updated: [String: Any] = [:]
            lock.apply(to: &updated)
            XCTAssertTrue(portrait === (updated[tall] as? MPMediaItemAnimatedArtwork))
        }
        lock.reset()
        var empty: [String: Any] = [:]
        lock.apply(to: &empty)
        XCTAssertTrue(empty.isEmpty)
    }

    func testMusicArtworkFitsRemainingSpaceWithoutCropping() {
        let portrait = CGSize(width: 900, height: 1200)
        for size in [CGSize(width: 320, height: 548), CGSize(width: 393, height: 760),
                     CGSize(width: 568, height: 300), CGSize(width: 844, height: 354),
                     CGSize(width: 768, height: 1024), CGSize(width: 1194, height: 834)] {
            let layout = MusicCoverLayout(size: size)
            XCTAssertEqual(layout.landscape, size.width > size.height)
            XCTAssertEqual(layout.fullBleed(for: portrait), !layout.landscape || layout.panoramic)
            XCTAssertEqual(layout.fullBleed(for: CGSize(width: 900, height: 900)), !layout.landscape || layout.panoramic)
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
        let saved = DiscoverWatchlistItem(id: "long", title: items[0].title, originalTitle: "Beyond the Mountains",
                                          year: 2026, posterURL: url, rating: 8.5)
        let other = DiscoverWatchlistItem(id: "short", title: "北方以北", mediaType: .anime)
        for theme in [KinoGlassTheme.daylight, KinoGlassTheme.obsidian] {
            let panel = VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("发现").font(.title.bold())
                    Spacer()
                    WatchlistShortcut(count: 2) {}
                }
                SearchScopeBar(scope: .vod, showsCounts: true, hitCount: { $0 == .live ? 0 : 1234 }, select: { _ in })
                WatchlistRow(item: saved)
                Divider()
                WatchlistRow(item: other)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(EditorialPalette.canvas(for: theme))
            .environment(\.kinoGlassTheme, theme)
            .environment(\.colorScheme, theme.colorScheme)
            .environment(\.kinoAccentPalette, theme == .daylight ? .mint : .terracotta)
            .dynamicTypeSize(theme == .daylight ? .xxLarge : .large)
            try await capture(panel, width: theme == .daylight ? 320 : 393, height: 480,
                              name: theme == .daylight ? "paper" : "obsidian")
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
        func makePlayer(for url: String, id: String, dark: Bool = true) -> MusicPlayerView {
            let track = MusicTrack(sourceKind: .netease, sourceID: id, title: "海风与日落 · 夏日漫游特别现场版",
                                   artists: ["海岸线"], album: "傍晚六点", duration: 246, artworkURL: url)
            let checkpoints = PlaybackCheckpointStore(fileURL: dir.appendingPathComponent(id + ".json"))
            checkpoints.saveSync(PlaybackCheckpoint(queue: [track], currentTrackID: track.id, currentIndex: 0,
                positionSeconds: 64, durationSeconds: 246, playbackMode: .listLoop, isPrivateFM: false, lyricOffset: 0))
            let coordinator = MusicPlayerCoordinator(keychain: KeychainStore(service: "layout-\(UUID().uuidString)"),
                                                     store: store, checkpointStore: checkpoints)
            return MusicPlayerView(coordinator: coordinator, palette: MusicCanvasPalette(isDark: dark),
                                   onOpenDrawer: {}, onOpenPlaylist: {}, onPlaylistDrag: { _, _ in }, onOpenDiscover: {})
        }
        let player = makePlayer(for: url, id: "fixture")
        try await capture(player, width: 320, height: 548, name: "compact")
        try await capture(player, width: 568, height: 300, name: "landscape")
        try await capture(player, width: 393, height: 760, name: "portrait")
        try await capture(player, width: 1180, height: 820, name: "panorama")
        try await capture(
            MusicArtworkImage(urlString: url, residentImage: image)
                .frame(width: 280, height: 280)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .modifier(MusicJacketSurface(position: -0.68, side: 280))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.08)),
            width: 393, height: 380, name: "jacket")
        let tallURL = "https://example.invalid/cover/960x1280.jpg"
        KinoImageCache.shared.storeDecodedImage(cover(height: 1280), for: tallURL)
        try await capture(makePlayer(for: tallURL, id: "tall"), width: 393, height: 760, name: "tall")

        // Exercise both extremes behind the drawer without depending on the
        // simulator's sheet animation or on a specific wallpaper.
        for dark in [true, false] {
            store.updateConfig { $0.fullScreenDynamicCover = dark }
            let drawer = MusicToolDrawerView(
                coordinator: player.coordinator, palette: MusicCanvasPalette(isDark: dark),
                onSwitchToCinema: {}, onOpenDiscover: {}, onOpenSettings: {}, onOpenShareCard: {}, onDismiss: {}
            )
            .environment(\.colorScheme, dark ? .dark : .light)
            .background(LinearGradient(colors: [.white, .black], startPoint: .leading, endPoint: .trailing))
            try await capture(drawer, width: dark ? 393 : 320, height: 420, name: dark ? "toolsDark" : "toolsLight")
            let sound = MusicSoundSheet(coordinator: player.coordinator, palette: MusicCanvasPalette(isDark: dark))
                .environment(\.colorScheme, dark ? .dark : .light)
            try await capture(sound, width: dark ? 393 : 320, height: dark ? 790 : 568,
                              name: dark ? "soundDark" : "soundLight")
        }
        try await capture(makePlayer(for: url, id: "sleeve", dark: false), width: 393, height: 760, name: "sleeve")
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
        if name == "compact" {
            // The cached cover has an orange sun here. Both the placeholder and
            // the dark canvas are neutral, even when the music glyph is visible.
            let source = try XCTUnwrap(result.cgImage)
            let patch = try XCTUnwrap(source.cropping(to: CGRect(
                x: CGFloat(source.width) * 0.46, y: CGFloat(source.height) * 0.17,
                width: CGFloat(source.width) * 0.08, height: CGFloat(source.height) * 0.04
            )))
            let sample = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            sample.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let pixel = try XCTUnwrap(sample.data).assumingMemoryBound(to: UInt8.self)
            XCTAssertGreaterThan(Int(pixel[0]) - Int(pixel[2]), 40, "Cached artwork must replace the placeholder")
        }
        let attachment = XCTAttachment(image: result, quality: .original)
        attachment.name = "artwork-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(view.bounds.size, rect.size)
        XCTAssertEqual(result.size, rect.size)
    }
}
