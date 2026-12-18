import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Unified Lgerkino Paper Listening Room Palette
// Inspiration: Kenya Hara's "White" (paper as a receptive vessel) unified 100% with Lgerkino's Warm Alabaster Paper (#F5F1E8).

struct MusicCanvasPalette: Equatable {
    let isDark: Bool

    static func resolve(_ mode: MusicAppearanceMode, appGlassTheme: KinoGlassTheme) -> MusicCanvasPalette {
        switch mode {
        case .followApp:
            return MusicCanvasPalette(isDark: appGlassTheme != .daylight)
        case .warmPaper:
            return MusicCanvasPalette(isDark: false)
        case .warmCharcoal:
            return MusicCanvasPalette(isDark: true)
        }
    }

    /// Primary Warm Alabaster Paper (#F5F1E8) / Warm Cinema Charcoal (#131210) — never stark #000000
    var canvas: Color {
        isDark ? Color(hex: 0x131210) : Color(hex: 0xF5F1E8)
    }

    /// Warm Rice-Paper vertical top stop (#F8F5EE -> #F5F1E8)
    var canvasTop: Color {
        isDark ? Color(hex: 0x161412) : Color(hex: 0xF8F5EE)
    }

    /// Warm Rice-Paper vertical bottom stop (#F8F5EE -> #F5F1E8)
    var canvasBottom: Color {
        isDark ? Color(hex: 0x131210) : Color(hex: 0xF5F1E8)
    }

    /// Recessed Warm Linen Sand (#EBE5D9) / Deep Charcoal Tray (#1B1916)
    var canvasRecessed: Color {
        isDark ? Color(hex: 0x1B1916) : Color(hex: 0xEBE5D9)
    }

    /// Elevated Archival Ivory Card (#FBF9F4) / Warm Slate (#201E1A)
    var surface: Color {
        isDark ? Color(hex: 0x201E1A) : Color(hex: 0xFBF9F4)
    }

    /// Tactile button / tile fill: Soft Sandstone (#EDE7DC) / Warm Umber (#2A2722)
    var tile: Color {
        isDark ? Color(hex: 0x2A2722) : Color(hex: 0xEDE7DC)
    }

    /// Deep Warm Espresso Ink (#24201C) / Warm Ivory (#F4F0E8)
    var textPrimary: Color {
        isDark ? Color(hex: 0xF4F0E8, opacity: 0.95) : Color(hex: 0x24201C)
    }

    /// Muted Umber (#7D746A) / Warm Stone (#A8A095)
    var textSecondary: Color {
        isDark ? Color(hex: 0xA8A095, opacity: 0.84) : Color(hex: 0x7D746A)
    }

    /// Driftwood (#948A7E) / Dim Warm Gray (#7A7268)
    var textTertiary: Color {
        isDark ? Color(hex: 0x7A7268, opacity: 0.72) : Color(hex: 0x948A7E, opacity: 0.76)
    }

    /// Editorial Chinese/Western Song Title Ink (#24201C)
    var titleInk: Color {
        isDark ? Color(hex: 0xF4F0E8, opacity: 0.95) : Color(hex: 0x24201C)
    }

    /// Editorial Artist · Album Subtitle Ink (#7D746A)
    var subtitleInk: Color {
        isDark ? Color(hex: 0xA8A095, opacity: 0.84) : Color(hex: 0x7D746A)
    }

    /// Active Lyric Dark Ink (#4A433C)
    var lyricActiveInk: Color {
        isDark ? Color(hex: 0xF4F0E8, opacity: 0.93) : Color(hex: 0x4A433C)
    }

    /// Intro Preview Lyric Ink (#5A524A)
    var lyricIntroInk: Color {
        isDark ? Color(hex: 0xE6DFD5, opacity: 0.80) : Color(hex: 0x5A524A)
    }

    /// Distance +1 Lyric Ink (#BDB5AA)
    var lyricFade1Ink: Color {
        isDark ? Color(hex: 0xA8A095, opacity: 0.56) : Color(hex: 0xBDB5AA)
    }

    /// Distance +2 Lyric Ink (#CBC4BA)
    var lyricFade2Ink: Color {
        isDark ? Color(hex: 0x8F877D, opacity: 0.40) : Color(hex: 0xCBC4BA)
    }

    /// Distance +3 Lyric Ink (#D8D1C7)
    var lyricFade3Ink: Color {
        isDark ? Color(hex: 0x7A7268, opacity: 0.28) : Color(hex: 0xD8D1C7)
    }

    /// Curved Tonearm Metallic Umber Ink (#4D453E)
    var tonearmInk: Color {
        isDark ? Color(hex: 0xC9C0B5) : Color(hex: 0x4D453E)
    }

    var tonearmPivotFill: Color {
        isDark ? Color(hex: 0x24211D) : Color(hex: 0xF7F3EB)
    }

    var tonearmPivotRing: Color {
        isDark ? Color(hex: 0xF5EFE6, opacity: 0.24) : Color(hex: 0xC5BEB3)
    }

    /// Architectural precision hairline (0.5pt warm sepia)
    var hairline: Color {
        isDark ? Color(hex: 0xF5EFE6, opacity: 0.12) : Color(hex: 0x3A2E22, opacity: 0.11)
    }

    var hairlineSubtle: Color {
        isDark ? Color(hex: 0xF5EFE6, opacity: 0.06) : Color(hex: 0x3A2E22, opacity: 0.06)
    }

    /// Primary ink for Braun-inspired scales and fine-liner strokes
    var inkStroke: Color {
        isDark ? Color(hex: 0xF4F0E8, opacity: 0.90) : Color(hex: 0x24201C, opacity: 0.90)
    }

    /// Lgerkino Vermilion Precision Indicator & Tonearm Stylus (#C0583A / #DF8C5E)
    var vermilion: Color {
        isDark ? Color(hex: 0xDF8C5E) : Color(hex: 0xC0583A)
    }

    /// Hanko Vermilion Seal Red for liked heart & active accent
    var sealRed: Color {
        isDark ? Color(hex: 0xE06256) : Color(hex: 0xC0583A)
    }

    /// Archival Cotton-Rag Album Jacket Board
    var paperSleeve: Color {
        isDark ? Color(hex: 0x2B2722) : Color(hex: 0xFAF8F3)
    }

    var paperInnerBorder: Color {
        isDark ? Color(hex: 0xF5EFE6, opacity: 0.12) : Color(hex: 0x3A2E22, opacity: 0.12)
    }

    var warmShadow: Color {
        isDark ? Color.black.opacity(0.46) : Color(hex: 0x2A2118, opacity: 0.14)
    }

    var preferredColorScheme: ColorScheme {
        isDark ? .dark : .light
    }
}

// MARK: - GPU-Cached Aged Newsprint Paper Grain (Rendered Once, 0% Per-Frame Draw Cost)

#if canImport(UIKit)
private final class NewsprintGrainTextureCache: @unchecked Sendable {
    static let shared = NewsprintGrainTextureCache()
    private let lock = NSLock()
    private var lightTile: UIImage?
    private var darkTile: UIImage?

    func grainTile(isDark: Bool) -> UIImage {
        lock.lock()
        if let existing = isDark ? darkTile : lightTile {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let rendered = renderGrainTile(isDark: isDark)
        lock.lock()
        if isDark {
            darkTile = rendered
        } else {
            lightTile = rendered
        }
        lock.unlock()
        return rendered
    }

    private func renderGrainTile(isDark: Bool) -> UIImage {
        let side: CGFloat = 192
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            // Deterministic LCG PRNG so paper fiber grain looks organic and consistent every launch
            var seed: UInt64 = isDark ? 0x9E3779B97F4A7C15 : 0x517CC1B727220A95
            func nextUnit() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((seed >> 33) & 0xFFFF) / 65535.0
            }

            // Fine cotton-rag paper speckles
            for _ in 0..<780 {
                let x = nextUnit() * side
                let y = nextUnit() * side
                let r = 0.45 + nextUnit() * 0.95
                let alpha = (isDark ? 0.045 : 0.055) * (0.35 + nextUnit() * 0.65)
                let color = isDark
                    ? UIColor(red: 0.95, green: 0.91, blue: 0.84, alpha: alpha)
                    : UIColor(red: 0.32, green: 0.25, blue: 0.17, alpha: alpha)
                cg.setFillColor(color.cgColor)
                cg.fill(CGRect(x: x, y: y, width: r, height: r))
            }

            // Delicate horizontal archival newsprint pulp fibers
            cg.setLineWidth(0.55)
            for _ in 0..<42 {
                let x = nextUnit() * side
                let y = nextUnit() * side
                let len = 4.0 + nextUnit() * 14.0
                let dy = (nextUnit() - 0.5) * 1.4
                let alpha = (isDark ? 0.032 : 0.042) * (0.4 + nextUnit() * 0.6)
                let color = isDark
                    ? UIColor(red: 0.90, green: 0.85, blue: 0.78, alpha: alpha)
                    : UIColor(red: 0.36, green: 0.28, blue: 0.19, alpha: alpha)
                cg.setStrokeColor(color.cgColor)
                cg.move(to: CGPoint(x: x, y: y))
                cg.addLine(to: CGPoint(x: x + len, y: y + dy))
                cg.strokePath()
            }
        }
    }
}
#endif

// MARK: - Unified Vintage Broadsheet Newsprint Backdrop (Warm Paper #F5F1E8 / Warm Charcoal #131210)

struct PaperListeningCanvasBackground: View {
    let palette: MusicCanvasPalette

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [palette.canvasTop, palette.canvasBottom],
                startPoint: .top,
                endPoint: .bottom
            )

            // Warm top-down archival skylight & gentle vintage paper edge patina
            RadialGradient(
                colors: [
                    palette.isDark
                        ? Color(hex: 0xDF8C5E, opacity: 0.055)
                        : Color(hex: 0xFFFDF8, opacity: 0.58),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.16),
                startRadius: 20,
                endRadius: 460
            )

            // Soft aged paper edge warmth (very restrained, never darkens center)
            LinearGradient(
                stops: [
                    .init(color: palette.isDark ? Color.black.opacity(0.18) : Color(hex: 0xC4B49A, opacity: 0.10), location: 0.0),
                    .init(color: Color.clear, location: 0.12),
                    .init(color: Color.clear, location: 0.88),
                    .init(color: palette.isDark ? Color.black.opacity(0.22) : Color(hex: 0xB8A68B, opacity: 0.13), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            #if canImport(UIKit)
            Image(uiImage: NewsprintGrainTextureCache.shared.grainTile(isDark: palette.isDark))
                .resizable(resizingMode: .tile)
                .opacity(palette.isDark ? 0.65 : 0.85)
                .allowsHitTesting(false)
            #endif
        }
        .ignoresSafeArea()
    }
}

/// Classic broadsheet double-hairline editorial rule (thick ink rule + fine secondary hairline).
struct BroadsheetDoubleRule: View {
    let palette: MusicCanvasPalette
    var heavyFirst: Bool = true

    var body: some View {
        VStack(spacing: 2.5) {
            Rectangle()
                .fill(palette.hairline.opacity(heavyFirst ? 1.55 : 0.85))
                .frame(height: heavyFirst ? 1.25 : 0.55)
            Rectangle()
                .fill(palette.hairline.opacity(heavyFirst ? 0.85 : 1.55))
                .frame(height: heavyFirst ? 0.55 : 1.25)
        }
        .allowsHitTesting(false)
    }
}

/// Interactive right-swipe back wrapper for custom full-screen Music spaces (Discover / Library / Lyrics).
struct MusicInteractiveSwipeBackModifier: ViewModifier {
    let isEnabled: Bool
    let edgeOnly: Bool
    let onDismiss: () -> Void

    @State private var dragX: CGFloat = 0
    @State private var isTracking: Bool = false

    func body(content: Content) -> some View {
        content
            .offset(x: max(0, dragX))
            .overlay(alignment: .leading) {
                if isEnabled && edgeOnly {
                    Color.clear
                        .frame(width: 34)
                        .contentShape(Rectangle())
                        .gesture(swipeBackGesture(requireLeftEdge: false))
                }
            }
            .simultaneousGesture(
                swipeBackGesture(requireLeftEdge: false),
                including: (isEnabled && !edgeOnly) ? .all : .none
            )
    }

    private func swipeBackGesture(requireLeftEdge: Bool) -> some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .onChanged { value in
                if requireLeftEdge && value.startLocation.x > 52 { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if !isTracking {
                    guard dx > 12 && abs(dx) > abs(dy) * 1.35 else { return }
                    isTracking = true
                }
                dragX = max(0, dx)
            }
            .onEnded { value in
                defer { isTracking = false }
                guard isTracking || dragX > 0 else { return }
                let dx = value.translation.width
                let predicted = value.predictedEndTranslation.width
                if dx > 76 || predicted > 180 {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeOut(duration: 0.20)) {
                        dragX = 0
                    }
                    onDismiss()
                } else {
                    withAnimation(.interactiveSpring(response: 0.30, dampingFraction: 0.84)) {
                        dragX = 0
                    }
                }
            }
    }
}

extension View {
    func musicSwipeRightToReturn(
        isEnabled: Bool = true,
        edgeOnly: Bool = true,
        onDismiss: @escaping () -> Void
    ) -> some View {
        modifier(MusicInteractiveSwipeBackModifier(isEnabled: isEnabled, edgeOnly: edgeOnly, onDismiss: onDismiss))
    }
}

// MARK: - Cached Async Artwork View (Same 640px Bucket as NowPlaying + Zero Flash)

#if canImport(UIKit)
private enum MusicArtworkImageLoader {
    static func memoryCached(for key: String, maxPixelSize: Int) -> UIImage? {
        if let mem = KinoImageCache.shared.memoryCachedImage(for: key, maxPixelSize: maxPixelSize) {
            return mem
        }
        if let fallback = MusicArtworkURLNormalizer.jooxFallback500URL(for: key),
           let mem = KinoImageCache.shared.memoryCachedImage(for: fallback, maxPixelSize: maxPixelSize) {
            return mem
        }
        return nil
    }

    static func load(for key: String, maxPixelSize: Int) async -> UIImage? {
        if let mem = memoryCached(for: key, maxPixelSize: maxPixelSize) {
            return mem
        }
        if let fetched = await KinoImageCache.shared.loadImage(from: key, maxPixelSize: maxPixelSize) {
            return fetched
        }
        guard !Task.isCancelled,
              let fallback = MusicArtworkURLNormalizer.jooxFallback500URL(for: key) else {
            return nil
        }
        return await KinoImageCache.shared.loadImage(from: fallback, maxPixelSize: maxPixelSize)
    }
}
#endif

struct MusicArtworkImage: View {
    let urlString: String?
    var placeholderSymbol: String = "music.note"
    var maxPixelSize: Int = 960
    var isDarkCanvas: Bool = false

    #if canImport(UIKit)
    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""
    #endif

    private var normalizedURL: String {
        MusicArtworkURLNormalizer.upgradeToHD(urlString) ?? ""
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: isDarkCanvas
                    ? [Color(hex: 0x26231F), Color(hex: 0x1A1815)]
                    : [Color(hex: 0xECE5D8), Color(hex: 0xE2D9C9)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            #if canImport(UIKit)
            if let img = displayedImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: placeholderSymbol)
                    .font(.system(size: 22, weight: .ultraLight))
                    .foregroundStyle(isDarkCanvas ? Color.white.opacity(0.28) : Color(hex: 0x675E54, opacity: 0.36))
            }
            #endif
        }
        .clipped()
        #if canImport(UIKit)
        .task(id: normalizedURL) {
            let key = normalizedURL
            guard !key.isEmpty else {
                loadedImage = nil
                loadedKey = ""
                return
            }
            if let mem = MusicArtworkImageLoader.memoryCached(for: key, maxPixelSize: maxPixelSize) {
                loadedImage = mem
                loadedKey = key
                return
            }
            let fetched = await MusicArtworkImageLoader.load(for: key, maxPixelSize: maxPixelSize)
            if !Task.isCancelled {
                loadedImage = fetched
                loadedKey = key
            }
        }
        #endif
    }

    #if canImport(UIKit)
    private var displayedImage: UIImage? {
        let key = normalizedURL
        guard !key.isEmpty else { return nil }
        // Instant synchronous memory hit avoids any 1-frame blank flash during swipe swap.
        if let mem = MusicArtworkImageLoader.memoryCached(for: key, maxPixelSize: maxPixelSize) {
            return mem
        }
        return loadedKey == key ? loadedImage : nil
    }
    #endif
}

// MARK: - GPU-Cached Translucent Smoky Vinyl Groove, Highlight & Label Overlay (Rendered Once, 0% Per-Frame Draw Cost)

#if canImport(UIKit)
private final class VinylPlatterTextureCache: @unchecked Sendable {
    static let shared = VinylPlatterTextureCache()
    private let lock = NSLock()
    private var cache: [Int: UIImage] = [:]

    func platterOverlayImage(pixelDiameter: Int) -> UIImage {
        let bucket = pixelDiameter <= 260 ? 240 : (pixelDiameter <= 520 ? 480 : 720)
        lock.lock()
        if let existing = cache[bucket] {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let rendered = renderPlatterOverlay(diameter: CGFloat(bucket))
        lock.lock()
        cache[bucket] = rendered
        lock.unlock()
        return rendered
    }

    /// Renders fine concentric grooves, 2 soft diagonal specular highlights (clearly visible while spinning),
    /// outer rim highlight, and off-white #F2ECE0 center paper label ("SIDE A" / "33 RPM") on a transparent layer
    /// so the smoky colored vinyl body behind it can smoothly transition hue on track switches with zero re-rendering.
    private func renderPlatterOverlay(diameter: CGFloat) -> UIImage {
        let size = CGSize(width: diameter, height: diameter)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let center = CGPoint(x: diameter * 0.5, y: diameter * 0.5)
            let radius = diameter * 0.5 - 1.0
            let colorSpace = CGColorSpaceCreateDeviceRGB()

            cg.saveGState()
            cg.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.clip()

            // 1. Subtle translucent depth vignette across playing surface
            let depthColors = [
                UIColor(white: 0.0, alpha: 0.06).cgColor,
                UIColor(white: 1.0, alpha: 0.04).cgColor,
                UIColor(white: 0.0, alpha: 0.14).cgColor
            ] as CFArray
            let depthLocs: [CGFloat] = [0.32, 0.70, 1.0]
            if let radial = CGGradient(colorsSpace: colorSpace, colors: depthColors, locations: depthLocs) {
                cg.drawRadialGradient(
                    radial,
                    startCenter: center,
                    startRadius: radius * 0.30,
                    endCenter: center,
                    endRadius: radius,
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }

            // 2. Dense fine concentric vinyl micro-grooves + 2 quiet track separation bands
            let grooveCount = 30
            let minRatio: CGFloat = 0.37
            let maxRatio: CGFloat = 0.972
            for idx in 0..<grooveCount {
                let t = CGFloat(idx) / CGFloat(max(1, grooveCount - 1))
                let rRatio = minRatio + (maxRatio - minRatio) * t
                let isTrackBand = (idx == 9 || idx == 20)

                // Dark recessed groove valley
                cg.setStrokeColor(UIColor(white: 0.0, alpha: isTrackBand ? 0.24 : 0.13).cgColor)
                cg.setLineWidth(isTrackBand ? max(1.1, diameter * 0.0028) : max(0.55, diameter * 0.0014))
                cg.addArc(center: center, radius: radius * rRatio, startAngle: 0, endAngle: .pi * 2, clockwise: false)
                cg.strokePath()

                // Delicate light-catching ridge right beside each groove
                cg.setStrokeColor(UIColor(red: 1.0, green: 0.99, blue: 0.96, alpha: isTrackBand ? 0.14 : 0.075).cgColor)
                cg.setLineWidth(max(0.45, diameter * 0.0011))
                cg.addArc(center: center, radius: radius * rRatio + max(0.6, diameter * 0.0014), startAngle: 0, endAngle: .pi * 2, clockwise: false)
                cg.strokePath()
            }

            // 3. Soft broad anisotropic diagonal sheen across the grooves
            cg.saveGState()
            cg.translateBy(x: center.x, y: center.y)
            cg.rotate(by: .pi / 4.3)
            let sheenColors = [
                UIColor.clear.cgColor,
                UIColor(red: 1.0, green: 0.99, blue: 0.96, alpha: 0.11).cgColor,
                UIColor.clear.cgColor,
                UIColor(red: 1.0, green: 0.99, blue: 0.96, alpha: 0.09).cgColor,
                UIColor.clear.cgColor
            ] as CFArray
            let sheenLocs: [CGFloat] = [0.0, 0.22, 0.50, 0.78, 1.0]
            if let linear = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: sheenLocs) {
                cg.drawLinearGradient(linear, start: CGPoint(x: -radius, y: 0), end: CGPoint(x: radius, y: 0), options: [])
            }
            cg.restoreGState()

            // 4. Two soft diagonal specular highlights (clearly visible gliding around grooves while spinning)
            drawDiagonalSpecularHighlight(
                in: cg,
                center: center,
                radius: radius,
                angleCenter: 0.74, // lower-right diagonal highlight matching reference image
                arcSpan: 0.42,
                peakAlpha: 0.27,
                diameter: diameter
            )
            drawDiagonalSpecularHighlight(
                in: cg,
                center: center,
                radius: radius,
                angleCenter: 0.74 + .pi, // opposing upper-left diagonal highlight
                arcSpan: 0.36,
                peakAlpha: 0.19,
                diameter: diameter
            )

            // 5. Crisp translucent outer chamfer rim
            cg.setStrokeColor(UIColor(red: 1.0, green: 0.99, blue: 0.96, alpha: 0.22).cgColor)
            cg.setLineWidth(max(1.0, diameter * 0.0032))
            cg.addArc(center: center, radius: radius - 0.6, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.strokePath()

            // 6. Center archival off-white paper label (#F2ECE0) with SIDE A / 33 RPM typography
            let labelR = radius * 0.33
            cg.setFillColor(UIColor(red: 0.949, green: 0.925, blue: 0.878, alpha: 1.0).cgColor)
            cg.addArc(center: center, radius: labelR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.fillPath()

            // Subtle sepia pressed-label outer hairline
            cg.setStrokeColor(UIColor(red: 0.302, green: 0.271, blue: 0.243, alpha: 0.24).cgColor)
            cg.setLineWidth(max(0.8, diameter * 0.0022))
            cg.addArc(center: center, radius: labelR * 0.86, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.strokePath()

            // Tiny vermilion (#C0583A) indexing mark on label
            cg.setFillColor(UIColor(red: 0.753, green: 0.345, blue: 0.227, alpha: 0.88).cgColor)
            let dotR = max(1.6, diameter * 0.0085)
            cg.addArc(
                center: CGPoint(x: center.x + labelR * 0.58, y: center.y),
                radius: dotR,
                startAngle: 0,
                endAngle: .pi * 2,
                clockwise: false
            )
            cg.fillPath()

            // Crisp micro-typography: "SIDE A" (top) & "33 RPM" (bottom)
            let labelFontSize = max(5.5, diameter * 0.024)
            let sideAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: labelFontSize, weight: .semibold),
                .foregroundColor: UIColor(red: 0.302, green: 0.271, blue: 0.243, alpha: 0.82),
                .kern: labelFontSize * 0.16
            ]
            let rpmAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: labelFontSize * 0.86, weight: .medium),
                .foregroundColor: UIColor(red: 0.490, green: 0.455, blue: 0.416, alpha: 0.78),
                .kern: labelFontSize * 0.12
            ]
            drawCenteredLabelText("SIDE A", attrs: sideAttrs, at: CGPoint(x: center.x, y: center.y - labelR * 0.44))
            drawCenteredLabelText("33 RPM", attrs: rpmAttrs, at: CGPoint(x: center.x, y: center.y + labelR * 0.46))

            // Center spindle hole
            let holeR = radius * 0.056
            cg.setFillColor(UIColor(red: 0.141, green: 0.125, blue: 0.110, alpha: 1.0).cgColor)
            cg.addArc(center: center, radius: holeR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.fillPath()

            cg.restoreGState()
        }
    }

    private func drawDiagonalSpecularHighlight(
        in cg: CGContext,
        center: CGPoint,
        radius: CGFloat,
        angleCenter: CGFloat,
        arcSpan: CGFloat,
        peakAlpha: CGFloat,
        diameter: CGFloat
    ) {
        let bandRadius = radius * 0.72
        let layers: [(spanScale: CGFloat, widthRatio: CGFloat, alphaScale: CGFloat)] = [
            (1.18, 0.088, 0.28),
            (0.92, 0.052, 0.52),
            (0.66, 0.026, 1.00)
        ]
        cg.saveGState()
        cg.setLineCap(.round)
        for layer in layers {
            let halfArc = arcSpan * 0.5 * layer.spanScale
            cg.setStrokeColor(UIColor(red: 1.0, green: 0.99, blue: 0.96, alpha: peakAlpha * layer.alphaScale).cgColor)
            cg.setLineWidth(max(2.0, diameter * layer.widthRatio))
            cg.addArc(
                center: center,
                radius: bandRadius,
                startAngle: angleCenter - halfArc,
                endAngle: angleCenter + halfArc,
                clockwise: false
            )
            cg.strokePath()
        }
        cg.restoreGState()
    }

    private func drawCenteredLabelText(_ text: String, attrs: [NSAttributedString.Key: Any], at point: CGPoint) {
        let ns = text as NSString
        let size = ns.size(withAttributes: attrs)
        let rect = CGRect(
            x: point.x - size.width * 0.5,
            y: point.y - size.height * 0.5,
            width: size.width,
            height: size.height
        )
        ns.draw(in: rect, withAttributes: attrs)
    }
}

/// CoreAnimation Render-Server GPU spinning vinyl overlay (14s/rev clockwise, 0% SwiftUI main-thread diffing, zero angle jump on pause/resume).
private struct HardwareSpinningVinylView: UIViewRepresentable {
    let diameter: CGFloat
    let isSpinning: Bool

    func makeUIView(context: Context) -> SpinningVinylHostView {
        let view = SpinningVinylHostView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.configure(diameter: diameter, spinning: isSpinning)
        return view
    }

    func updateUIView(_ uiView: SpinningVinylHostView, context: Context) {
        uiView.configure(diameter: diameter, spinning: isSpinning)
    }

    final class SpinningVinylHostView: UIView {
        private let imageView = UIImageView()
        private var currentBucket: Int = 0
        private var hasAnimation = false
        private var isCurrentlySpinning = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            imageView.contentMode = .scaleAspectFit
            addSubview(imageView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            imageView.frame = bounds
        }

        func configure(diameter: CGFloat, spinning: Bool) {
            let scale = UIScreen.main.scale
            let px = Int((diameter * scale).rounded())
            let bucket = px <= 260 ? 240 : (px <= 520 ? 480 : 720)
            if bucket != currentBucket {
                currentBucket = bucket
                imageView.image = VinylPlatterTextureCache.shared.platterOverlayImage(pixelDiameter: px)
            }

            if !hasAnimation {
                let anim = CABasicAnimation(keyPath: "transform.rotation.z")
                anim.fromValue = 0.0
                anim.toValue = Double.pi * 2.0
                anim.duration = 14.0
                anim.repeatCount = .infinity
                anim.isRemovedOnCompletion = false
                imageView.layer.add(anim, forKey: "vinylSpin")
                hasAnimation = true
                // Start paused until `spinning` turns true
                let pausedTime = imageView.layer.convertTime(CACurrentMediaTime(), from: nil)
                imageView.layer.speed = 0.0
                imageView.layer.timeOffset = pausedTime
                isCurrentlySpinning = false
            }

            guard spinning != isCurrentlySpinning else { return }
            isCurrentlySpinning = spinning
            if spinning {
                let pausedTime = imageView.layer.timeOffset
                imageView.layer.speed = 1.0
                imageView.layer.timeOffset = 0.0
                imageView.layer.beginTime = 0.0
                let timeSincePause = imageView.layer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
                imageView.layer.beginTime = timeSincePause
            } else {
                let pausedTime = imageView.layer.convertTime(CACurrentMediaTime(), from: nil)
                imageView.layer.speed = 0.0
                imageView.layer.timeOffset = pausedTime
            }
        }
    }
}
#endif

// MARK: - Museum-Grade Archival Album Sleeve + Translucent Smoky Colored Vinyl + Curved Minimalist Tonearm

struct PhysicalVinylSleeveView: View {
    let artworkURL: String?
    let sleeveSize: CGFloat
    let isPlaying: Bool
    let palette: MusicCanvasPalette
    var discPeekingRatio: CGFloat = 0.31
    var showHandDrawnHeartOverlay: Bool = false
    var showTangentialStylus: Bool = false
    var allowDiscSpin: Bool = true

    @State private var vinylTint: SmokyVinylTint = .warmCharcoalFallback

    private var normalizedArtworkURL: String {
        MusicArtworkURLNormalizer.upgradeToHD(artworkURL) ?? ""
    }

    /// Synchronized play/pause choreography easing: cubic-bezier(0.22, 1, 0.36, 1) over 0.70s.
    private static let mechanicalAnimation = Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.70)

    var body: some View {
        let isHeroScale = sleeveSize >= 160
        let outerRadius: CGFloat = isHeroScale ? 6 : 4
        let borderPadding: CGFloat = isHeroScale ? 8.5 : max(4.5, sleeveSize * 0.052)
        let innerArtworkSide = max(12, sleeveSize - borderPadding * 2)
        let innerRadius: CGFloat = isHeroScale ? 2.5 : 2.0

        // Translucent smoky colored vinyl diameter ~90% of sleeve
        let discDiameter = sleeveSize * 0.90
        let playingDiscLeadX = sleeveSize + sleeveSize * discPeekingRatio - discDiameter
        // On pause, vinyl slides left into the sleeve by 26pt (within 24–28pt) on hero sleeve
        let pauseRetractShift: CGFloat = isPlaying ? 0 : -min(26, sleeveSize * 0.14)
        let discOffsetX = playingDiscLeadX + pauseRetractShift

        let totalWidth = showTangentialStylus
            ? (sleeveSize * 1.40)
            : (sleeveSize + sleeveSize * discPeekingRatio * 0.72)

        ZStack(alignment: .leading) {
            // 1. Translucent smoky colored LP disc (90% of sleeve) with fine grooves, 2 diagonal highlights & #F2ECE0 center label
            ZStack {
                // Solid Animatable Color base guarantees buttery SwiftUI RGB interpolation on every track switch
                Circle()
                    .fill(vinylTint.midColor)
                    .overlay(
                        RadialGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.10), location: 0.0),
                                .init(color: Color.clear, location: 0.56),
                                .init(color: Color.black.opacity(0.28), location: 1.0)
                            ],
                            center: .center,
                            startRadius: discDiameter * 0.14,
                            endRadius: discDiameter * 0.50
                        )
                    )
                    .opacity(palette.isDark ? 0.93 : 0.88)

                #if canImport(UIKit)
                if allowDiscSpin {
                    HardwareSpinningVinylView(diameter: discDiameter, isSpinning: isPlaying)
                } else {
                    Image(uiImage: VinylPlatterTextureCache.shared.platterOverlayImage(pixelDiameter: Int(discDiameter * 2)))
                        .resizable()
                        .scaledToFit()
                }
                #endif
            }
            .frame(width: discDiameter, height: discDiameter)
            .clipShape(Circle())
            .shadow(
                color: palette.isDark ? Color.black.opacity(0.36) : Color(hex: 0x24201C, opacity: 0.13),
                radius: isHeroScale ? 10 : 6,
                x: 3,
                y: 5
            )
            .offset(x: discOffsetX)
            .animation(Self.mechanicalAnimation, value: isPlaying)
            .animation(.easeInOut(duration: 0.55), value: vinylTint)

            // 2. Minimalist curved thin tonearm anchored at top-right circular pivot with vermilion #C0583A stylus
            if showTangentialStylus {
                CurvedTonearmView(
                    isEngaged: isPlaying,
                    sleeveSize: sleeveSize,
                    palette: palette
                )
                .frame(width: totalWidth, height: sleeveSize)
                .animation(Self.mechanicalAnimation, value: isPlaying)
            }

            // 3. Archival matte warm-paper physical album jacket (narrow 8.5pt white border, 6pt corner radius, left spine micro-shadow)
            ZStack {
                RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                    .fill(palette.paperSleeve)
                    .overlay(
                        // Soft left paper-spine micro-shadow simulating physical cardboard jacket thickness
                        HStack(spacing: 0) {
                            LinearGradient(
                                stops: [
                                    .init(color: Color(hex: 0x24201C, opacity: palette.isDark ? 0.42 : 0.095), location: 0.0),
                                    .init(color: Color(hex: 0x24201C, opacity: palette.isDark ? 0.18 : 0.035), location: 0.38),
                                    .init(color: Color.white.opacity(palette.isDark ? 0.06 : 0.55), location: 0.62),
                                    .init(color: Color.clear, location: 1.0)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: isHeroScale ? 11 : 6)
                            Spacer(minLength: 0)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: outerRadius, style: .continuous))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                            .stroke(palette.paperInnerBorder, lineWidth: 0.6)
                    )

                if showHandDrawnHeartOverlay {
                    HandDrawnHeartPath()
                        .stroke(
                            palette.sealRed,
                            style: StrokeStyle(lineWidth: max(2.6, sleeveSize * 0.03), lineCap: .round, lineJoin: .round)
                        )
                        .frame(width: sleeveSize * 0.42, height: sleeveSize * 0.38)
                        .rotationEffect(.degrees(-4))
                } else {
                    MusicArtworkImage(
                        urlString: artworkURL,
                        maxPixelSize: isHeroScale ? 960 : 480,
                        isDarkCanvas: palette.isDark
                    )
                    .frame(width: innerArtworkSide, height: innerArtworkSide)
                    .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                            .stroke(Color.black.opacity(palette.isDark ? 0.22 : 0.06), lineWidth: 0.5)
                    )
                }
            }
            .frame(width: sleeveSize, height: sleeveSize)
            .shadow(
                color: palette.warmShadow,
                radius: palette.isDark ? 16 : 15,
                x: 0,
                y: 9
            )
        }
        .frame(width: totalWidth, height: sleeveSize, alignment: .leading)
        .onAppear {
            if let cached = MusicVinylTintExtractor.shared.cachedTint(for: normalizedArtworkURL) {
                vinylTint = cached
            }
        }
        .task(id: normalizedArtworkURL) {
            let key = normalizedArtworkURL
            guard !key.isEmpty else {
                withAnimation(.easeInOut(duration: 0.55)) {
                    vinylTint = .warmCharcoalFallback
                }
                return
            }
            if let cached = MusicVinylTintExtractor.shared.cachedTint(for: key) {
                withAnimation(.easeInOut(duration: 0.55)) {
                    vinylTint = cached
                }
                return
            }
            #if canImport(UIKit)
            let pixelSize = isHeroScale ? 960 : 480
            let image = await MusicArtworkImageLoader.load(for: key, maxPixelSize: pixelSize)
            guard !Task.isCancelled else { return }
            if let image {
                let extracted = await MusicVinylTintExtractor.shared.extractTint(for: key, image: image)
                if !Task.isCancelled {
                    withAnimation(.easeInOut(duration: 0.55)) {
                        vinylTint = extracted
                    }
                }
            } else {
                withAnimation(.easeInOut(duration: 0.55)) {
                    vinylTint = .warmCharcoalFallback
                }
            }
            #endif
        }
    }
}

/// Minimalist curved thin tonearm anchored at a top-right circular pivot base (#4D453E, 1.5pt)
/// with a vermilion (#C0583A) cartridge/stylus resting naturally on the spinning grooves.
/// Playing: 0° dropped onto grooves; Paused: lifts counterclockwise by 17° (-17°) off the record.
private struct CurvedTonearmView: View {
    let isEngaged: Bool
    let sleeveSize: CGFloat
    let palette: MusicCanvasPalette

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            let pivot = CGPoint(x: sleeveSize * 1.33, y: sleeveSize * 0.155)
            let pivotAnchor = UnitPoint(x: pivot.x / max(1, w), y: pivot.y / max(1, h))

            let tip = CGPoint(x: pivot.x - sleeveSize * 0.105, y: sleeveSize * 0.675)
            let ctrl1 = CGPoint(x: pivot.x + sleeveSize * 0.008, y: sleeveSize * 0.37)
            let ctrl2 = CGPoint(x: pivot.x - sleeveSize * 0.025, y: sleeveSize * 0.55)

            let pivotOuterDiameter = max(18, min(24, sleeveSize * 0.088))
            let pivotPinDiameter = max(5.0, min(6.5, sleeveSize * 0.025))
            let stylusWidth = max(5.0, min(6.2, sleeveSize * 0.023))
            let stylusHeight = max(10.0, min(13.0, sleeveSize * 0.048))

            ZStack {
                // Rotating curved tonearm shaft + vermilion stylus cartridge around the top-right pivot
                ZStack {
                    Path { p in
                        p.move(to: pivot)
                        p.addCurve(to: tip, control1: ctrl1, control2: ctrl2)
                    }
                    .stroke(
                        palette.tonearmInk,
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )

                    // Vermilion (#C0583A) small cartridge / stylus naturally tangent to the vinyl grooves
                    RoundedRectangle(cornerRadius: 1.4, style: .continuous)
                        .fill(palette.vermilion)
                        .frame(width: stylusWidth, height: stylusHeight)
                        .rotationEffect(.degrees(27))
                        .position(tip)
                }
                .rotationEffect(.degrees(isEngaged ? 0 : -17), anchor: pivotAnchor)

                // Stationary top-right circular pivot base housing
                ZStack {
                    Circle()
                        .fill(palette.tonearmPivotFill)
                        .frame(width: pivotOuterDiameter, height: pivotOuterDiameter)
                        .overlay(
                            Circle()
                                .stroke(palette.tonearmPivotRing, lineWidth: 0.9)
                        )
                    Circle()
                        .fill(palette.tonearmInk)
                        .frame(width: pivotPinDiameter, height: pivotPinDiameter)
                }
                .position(pivot)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Hand-Drawn Hanko Seal Heart & Top FM Tuner

struct HandDrawnHeartPath: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.50, y: h * 0.90))
        p.addCurve(
            to: CGPoint(x: w * 0.08, y: h * 0.36),
            control1: CGPoint(x: w * 0.28, y: h * 0.74),
            control2: CGPoint(x: w * 0.06, y: h * 0.55)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.50, y: h * 0.25),
            control1: CGPoint(x: w * 0.09, y: h * 0.12),
            control2: CGPoint(x: w * 0.36, y: h * 0.06)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.92, y: h * 0.35),
            control1: CGPoint(x: w * 0.65, y: h * 0.05),
            control2: CGPoint(x: w * 0.93, y: h * 0.13)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.49, y: h * 0.91),
            control1: CGPoint(x: w * 0.91, y: h * 0.56),
            control2: CGPoint(x: w * 0.70, y: h * 0.75)
        )
        return p
    }
}

struct HandDrawnHeartButton: View {
    let isLiked: Bool
    let palette: MusicCanvasPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLiked {
                    HandDrawnHeartPath()
                        .fill(palette.sealRed.opacity(0.20))
                }
                HandDrawnHeartPath()
                    .stroke(
                        isLiked ? palette.sealRed : palette.textSecondary,
                        style: StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round)
                    )
            }
            .frame(width: 22, height: 20)
            .padding(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaleEffect(isLiked ? 1.07 : 1.0)
        .animation(.spring(response: 0.30, dampingFraction: 0.58), value: isLiked)
        .accessibilityLabel(isLiked ? "取消喜欢" : "喜欢")
    }
}

/// Delicate hand-drawn radio-wave icon with single Dieter Rams Braun status indicator dot.
struct HandDrawnRadioButton: View {
    let isActiveFM: Bool
    let palette: MusicCanvasPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Canvas { ctx, size in
                    let cx = size.width * 0.5
                    let cy = size.height * 0.54
                    let strokeColor = isActiveFM ? palette.inkStroke : palette.textSecondary

                    var dot = Path()
                    dot.addEllipse(in: CGRect(x: cx - 2.2, y: cy - 2.2, width: 4.4, height: 4.4))
                    ctx.stroke(dot, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))

                    var leftInner = Path()
                    leftInner.move(to: CGPoint(x: cx - 5.4, y: cy - 4.6))
                    leftInner.addQuadCurve(to: CGPoint(x: cx - 5.1, y: cy + 4.8), control: CGPoint(x: cx - 8.5, y: cy + 0.2))
                    ctx.stroke(leftInner, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))

                    var leftOuter = Path()
                    leftOuter.move(to: CGPoint(x: cx - 9.2, y: cy - 7.6))
                    leftOuter.addQuadCurve(to: CGPoint(x: cx - 8.8, y: cy + 7.8), control: CGPoint(x: cx - 13.5, y: cy + 0.1))
                    ctx.stroke(leftOuter, with: .color(strokeColor.opacity(0.82)), style: StrokeStyle(lineWidth: 1.15, lineCap: .round))

                    var rightInner = Path()
                    rightInner.move(to: CGPoint(x: cx + 5.3, y: cy - 4.8))
                    rightInner.addQuadCurve(to: CGPoint(x: cx + 5.5, y: cy + 4.6), control: CGPoint(x: cx + 8.7, y: cy - 0.1))
                    ctx.stroke(rightInner, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))

                    var rightOuter = Path()
                    rightOuter.move(to: CGPoint(x: cx + 9.0, y: cy - 7.8))
                    rightOuter.addQuadCurve(to: CGPoint(x: cx + 9.4, y: cy + 7.6), control: CGPoint(x: cx + 13.7, y: cy + 0.2))
                    ctx.stroke(rightOuter, with: .color(strokeColor.opacity(0.82)), style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
                }
                .frame(width: 34, height: 24)

                if isActiveFM {
                    Circle()
                        .fill(palette.vermilion)
                        .frame(width: 5.5, height: 5.5)
                        .offset(x: 2, y: 0)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.34, dampingFraction: 0.72), value: isActiveFM)
        .accessibilityLabel(isActiveFM ? "私人 FM 已开启，轻点切回标准播放" : "切换到私人 FM")
    }
}

// MARK: - Braun Tactile Play/Pause Disc (Mechanical Depress + Architectural Concentric Ring)
// Inspiration: Dieter Rams Braun SK 4 / TP 1 precision push-button × Teenage Engineering tactile relay feel.

struct BraunTactilePlayButton: View {
    let isPlaying: Bool
    let isBuffering: Bool
    let palette: MusicCanvasPalette
    var size: CGFloat = 64
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                // Warm matte recessed paper-ceramic disc
                Circle()
                    .fill(palette.surface)
                    .shadow(
                        color: palette.warmShadow.opacity(0.75),
                        radius: 8,
                        x: 0,
                        y: 4
                    )

                // Outer precision Braun bezel ring
                Circle()
                    .stroke(
                        isPlaying ? palette.inkStroke.opacity(0.85) : palette.hairline,
                        lineWidth: isPlaying ? 1.25 : 1.0
                    )

                // Subtle inner hairline ring (architectural instrument detail)
                Circle()
                    .stroke(
                        isPlaying ? palette.vermilion.opacity(0.28) : palette.hairlineSubtle,
                        lineWidth: 0.75
                    )
                    .padding(4.5)

                if isBuffering {
                    ProgressView()
                        .tint(palette.inkStroke)
                        .scaleEffect(0.85)
                } else if isPlaying {
                    // Crisp machined pause bars
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 1.6, style: .continuous)
                            .fill(palette.inkStroke)
                            .frame(width: 3.4, height: 17)
                        RoundedRectangle(cornerRadius: 1.6, style: .continuous)
                            .fill(palette.inkStroke)
                            .frame(width: 3.4, height: 17)
                    }
                    .transition(.scale(scale: 0.82).combined(with: .opacity))
                } else {
                    // Optically centered sculptural play triangle
                    Path { p in
                        let w: CGFloat = 15
                        let h: CGFloat = 18
                        p.move(to: CGPoint(x: 2, y: 1))
                        p.addLine(to: CGPoint(x: w, y: h * 0.5))
                        p.addLine(to: CGPoint(x: 2, y: h - 1))
                        p.closeSubpath()
                    }
                    .fill(palette.inkStroke)
                    .frame(width: 16, height: 18)
                    .offset(x: 1.5)
                    .transition(.scale(scale: 0.82).combined(with: .opacity))
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(TactileRelayButtonStyle())
        .animation(.spring(response: 0.26, dampingFraction: 0.78), value: isPlaying)
        .accessibilityLabel(isPlaying ? "暂停" : "播放")
    }
}

/// Snappy, mechanical push-button feedback honoring Teenage Engineering hardware relays.
private struct TactileRelayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.18, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

// MARK: - Architectural Vernier Scrubber (Braun Frequency Dial × Isolated 4Hz Clock)

struct VernierProgressBarView: View {
    @ObservedObject var clock: MusicPlaybackClock
    let palette: MusicCanvasPalette
    let onSeek: (TimeInterval) -> Void

    @State private var isDragging: Bool = false
    @State private var dragProgress: Double = 0

    private var displayedProgress: Double {
        isDragging ? dragProgress : clock.progress
    }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let clamped = min(max(displayedProgress, 0), 1)
                let needleX = width * clamped
                let midY = geo.size.height * 0.5

                ZStack(alignment: .leading) {
                    // Subtle Braun tuning dial calibration ticks (0%, 25%, 50%, 75%, 100%)
                    HStack(spacing: 0) {
                        ForEach(0..<5, id: \.self) { idx in
                            Rectangle()
                                .fill(palette.hairline)
                                .frame(width: 0.8, height: idx == 2 ? 7 : 4.5)
                            if idx < 4 { Spacer(minLength: 0) }
                        }
                    }
                    .offset(y: 0)

                    // Base hairline rail
                    Capsule()
                        .fill(palette.hairline)
                        .frame(height: isDragging ? 2.4 : 1.3)

                    // Elapsed espresso ink trace
                    Capsule()
                        .fill(palette.inkStroke)
                        .frame(width: max(0, needleX), height: isDragging ? 2.6 : 1.55)

                    // Precision terracotta vernier needle
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(palette.vermilion)
                        .frame(width: isDragging ? 3.2 : 2.4, height: isDragging ? 16 : 11.5)
                        .position(x: min(max(needleX, 2), width - 2), y: midY)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isDragging {
                                KinoHaptics.shared.selection()
                            }
                            isDragging = true
                            dragProgress = min(max(value.location.x / width, 0), 1)
                            clock.scrubbingTime = clock.duration > 0 ? clock.duration * dragProgress : nil
                        }
                        .onEnded { value in
                            let ratio = min(max(value.location.x / width, 0), 1)
                            isDragging = false
                            clock.scrubbingTime = nil
                            if clock.duration > 0 {
                                onSeek(clock.duration * ratio)
                            }
                        }
                )
            }
            .frame(height: 24)

            // ECM stillness: timestamps stay hidden at rest, appear softly in Swiss monospaced type only while scrubbing
            HStack {
                Text(Self.formatTime(isDragging ? clock.duration * dragProgress : clock.effectiveTime))
                Spacer()
                Text(Self.formatTime(clock.duration))
            }
            .font(.system(size: 10.5, weight: .regular, design: .monospaced))
            .foregroundStyle(palette.textSecondary)
            .opacity(isDragging && clock.duration > 0 ? 1 : 0)
            .frame(height: 13)
        }
        .animation(.easeOut(duration: 0.16), value: isDragging)
        .onDisappear {
            if isDragging {
                isDragging = false
                clock.scrubbingTime = nil
            }
        }
    }

    private static func formatTime(_ sec: TimeInterval) -> String {
        let total = max(0, Int(sec.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

// MARK: - Delicate Editorial Ink Strokes (Shared Across Playlist & Discover)

struct HandDrawnWaveStrokePath: Shape {
    var amplitude: CGFloat = 1.0

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let midY = rect.midY
        let w = rect.width
        p.move(to: CGPoint(x: 0, y: midY + amplitude * 0.3))
        p.addCurve(
            to: CGPoint(x: w * 0.35, y: midY - amplitude * 0.6),
            control1: CGPoint(x: w * 0.12, y: midY - amplitude * 0.8),
            control2: CGPoint(x: w * 0.24, y: midY + amplitude * 0.5)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.72, y: midY + amplitude * 0.5),
            control1: CGPoint(x: w * 0.48, y: midY - amplitude * 0.7),
            control2: CGPoint(x: w * 0.60, y: midY + amplitude * 0.9)
        )
        p.addQuadCurve(
            to: CGPoint(x: w, y: midY - amplitude * 0.2),
            control: CGPoint(x: w * 0.86, y: midY - amplitude * 0.4)
        )
        return p
    }
}

/// Delicate curved upward brushstroke at bottom edge hinting swipe up for Playlist space.
struct HandDrawnUpwardArc: View {
    let palette: MusicCanvasPalette

    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            p.move(to: CGPoint(x: 2, y: size.height - 2))
            p.addQuadCurve(
                to: CGPoint(x: size.width - 2, y: size.height - 2),
                control: CGPoint(x: size.width * 0.5, y: 1.5)
            )
            ctx.stroke(p, with: .color(palette.textTertiary), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
        }
        .frame(width: 28, height: 8)
    }
}

/// Hand-drawn ink brushstroke underline for active editorial tabs.
struct HandDrawnBrushUnderline: View {
    let palette: MusicCanvasPalette
    var width: CGFloat = 30

    var body: some View {
        HandDrawnWaveStrokePath(amplitude: 1.0)
            .stroke(palette.vermilion, style: StrokeStyle(lineWidth: 1.65, lineCap: .round))
            .frame(width: width, height: 6)
    }
}

/// Hand-drawn horizontal organic ink divider used in Playlist & Discover catalogs.
struct HandDrawnInkDivider: View {
    let palette: MusicCanvasPalette

    var body: some View {
        HandDrawnWaveStrokePath(amplitude: 0.7)
            .stroke(palette.hairline, style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
            .frame(height: 6)
    }
}

/// Delicate hand-drawn open play triangle for the unboxed "我喜欢的音乐" collector hero.
struct HandDrawnPlayTriangleButton: View {
    let palette: MusicCanvasPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Canvas { ctx, size in
                var p = Path()
                p.move(to: CGPoint(x: 3, y: 2.5))
                p.addLine(to: CGPoint(x: size.width - 2.5, y: size.height * 0.51))
                p.addLine(to: CGPoint(x: 3.5, y: size.height - 2.5))
                p.closeSubpath()
                ctx.stroke(p, with: .color(palette.inkStroke), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 20, height: 22)
            .padding(6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
