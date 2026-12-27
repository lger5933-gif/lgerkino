import Accelerate
import CoreGraphics
import ImageIO
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Cover Paint Result

/// Extracted dominant color and progressive-blur melted artwork for full-bleed Yingxia-style backdrops.
public struct KinoCoverPaint: @unchecked Sendable {
    public let image: CGImage
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(image: CGImage, red: Double, green: Double, blue: Double) {
        self.image = image
        self.red = red
        self.green = green
        self.blue = blue
    }

    public var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: 1.0)
    }

    /// Relative sRGB luminance (`0.2126*R + 0.7152*G + 0.0722*B`).
    public var luminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// Automatically chooses light ink (`isDark == true`) vs dark ink (`isDark == false`) for text over this canvas.
    public var isDark: Bool {
        luminance < 0.58
    }

    public var primaryInk: Color {
        isDark ? Color(hex: 0xF5F6F8) : Color(hex: 0x10141D)
    }

    public var secondaryInk: Color {
        isDark ? Color(hex: 0xF5F6F8).opacity(0.76) : Color(hex: 0x10141D).opacity(0.68)
    }
}

// MARK: - Theme-aware canvas & ink for poster-lit pages

public extension KinoCoverPaint {
    /// The poster's dominant color softly washed into warm alabaster paper (`#F5F1E8`).
    var mistColor: Color {
        let t = 0.84
        return Color(
            .sRGB,
            red: red * (1 - t) + 0.961 * t,
            green: green * (1 - t) + 0.945 * t,
            blue: blue * (1 - t) + 0.910 * t,
            opacity: 1
        )
    }
}

public enum KinoPaintStyle {
    public static let daylightInk = Color(hex: 0x1E1A16)
    public static let warmPaperCanvas = Color(hex: 0xF5F1E8)

    public static func canvas(_ paint: KinoCoverPaint?, _ theme: KinoGlassTheme) -> Color {
        if theme == .daylight {
            // Unified warm alabaster paper canvas across Discover, Watch Now, and Detail views.
            return warmPaperCanvas
        }
        return paint?.color ?? KinoTheme.Palette.canvas
    }

    public static func primaryInk(_ paint: KinoCoverPaint?, _ theme: KinoGlassTheme) -> Color {
        theme == .daylight ? daylightInk : (paint?.primaryInk ?? KinoTheme.Palette.textPrimary)
    }

    public static func secondaryInk(_ paint: KinoCoverPaint?, _ theme: KinoGlassTheme) -> Color {
        theme == .daylight ? Color(hex: 0x675E54) : (paint?.secondaryInk ?? KinoTheme.Palette.textSecondary)
    }

    public static func isDarkCanvas(_ paint: KinoCoverPaint?, _ theme: KinoGlassTheme) -> Bool {
        theme == .daylight ? false : (paint?.isDark ?? true)
    }
}

// MARK: - Background Actor Cover Painter (vImage + Saturation-Weighted Palette Extraction)

public actor KinoCoverPainter {
    public static let shared = KinoCoverPainter()

    private var cache: [String: KinoCoverPaint] = [:]
    private var lruKeys: [String] = []
    private var inflight: [String: Task<KinoCoverPaint?, Never>] = [:]
    private let maxCacheCount = 16

    public init() {}

    /// Fetches (via `KinoImageCache`), extracts dominant lower-half color, and renders progressive bottom-melt artwork.
    public func paint(for urlString: String) async -> KinoCoverPaint? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let hit = cache[trimmed] {
            touchLRU(trimmed)
            return hit
        }

        if let existing = inflight[trimmed] {
            return await existing.value
        }

        #if canImport(UIKit)
        let job = Task<KinoCoverPaint?, Never> {
            guard let uiImage = await KinoImageCache.shared.loadImage(from: trimmed, maxPixelSize: 960),
                  let cgImage = uiImage.cgImage else {
                return nil
            }
            return await Task.detached(priority: .utility) {
                Self.renderBlurredMelt(cgImage: cgImage)
            }.value
        }
        inflight[trimmed] = job
        let painted = await job.value
        inflight.removeValue(forKey: trimmed)

        if let painted {
            insertCache(painted, for: trimmed)
        }
        return painted
        #else
        return nil
        #endif
    }

    private func touchLRU(_ key: String) {
        if let idx = lruKeys.firstIndex(of: key) {
            lruKeys.remove(at: idx)
        }
        lruKeys.append(key)
    }

    private func insertCache(_ paint: KinoCoverPaint, for key: String) {
        cache[key] = paint
        touchLRU(key)
        while lruKeys.count > maxCacheCount {
            let evicted = lruKeys.removeFirst()
            cache.removeValue(forKey: evicted)
        }
    }

    // MARK: - Pure Algorithmic Color Extraction & vImage Progressive Melt

    /// Saturation-weighted 24x36 lower-half color binning that filters out white subtitles & black letterbox bars.
    public static func extractDominantColor(from cgImage: CGImage) -> (red: Double, green: Double, blue: Double, isDark: Bool) {
        let sampleW = 24
        let sampleH = 36
        let bytesPerPixel = 4
        let bytesPerRow = sampleW * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: sampleH * bytesPerRow)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &pixels,
                width: sampleW,
                height: sampleH,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            return (0.07, 0.09, 0.14, true)
        }

        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        struct ColorBin {
            var weightSum: Double = 0
            var rSum: Double = 0
            var gSum: Double = 0
            var bSum: Double = 0
        }

        // Quantize into 6x6x6 = 216 bins
        var bins = [Int: ColorBin]()
        // In CGContext (origin bottom-left), lower half of the visual image corresponds to y in 0..<(sampleH / 2)
        let lowerEndY = sampleH / 2

        for y in 0..<lowerEndY {
            for x in 0..<sampleW {
                let offset = (y * sampleW + x) * bytesPerPixel
                let a = Double(pixels[offset + 3]) / 255.0
                if a < 0.15 { continue }

                let r = min(1.0, Double(pixels[offset]) / 255.0 / max(a, 0.001))
                let g = min(1.0, Double(pixels[offset + 1]) / 255.0 / max(a, 0.001))
                let b = min(1.0, Double(pixels[offset + 2]) / 255.0 / max(a, 0.001))

                let maxC = max(r, max(g, b))
                let minC = min(r, min(g, b))
                let delta = maxC - minC
                let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b

                // Filter out pure/near-white subtitles and pure/near-black letterbox bars
                if luma > 0.88 && delta < 0.14 { continue }
                if luma < 0.08 { continue }

                let saturation = maxC > 0.001 ? (delta / maxC) : 0.0
                // Saturation dominates the palette so muted posters do not collapse
                // into a flat gray-brown wash. Neutral pixels still contribute enough
                // weight to avoid forcing an unrelated accent color.
                let weight = 0.18 + saturation * 2.25

                let rq = min(5, max(0, Int(r * 5.99)))
                let gq = min(5, max(0, Int(g * 5.99)))
                let bq = min(5, max(0, Int(b * 5.99)))
                let binKey = (rq * 36) + (gq * 6) + bq

                var bin = bins[binKey] ?? ColorBin()
                bin.weightSum += weight
                bin.rSum += r * weight
                bin.gSum += g * weight
                bin.bSum += b * weight
                bins[binKey] = bin
            }
        }

        guard let best = bins.values.max(by: { $0.weightSum < $1.weightSum }), best.weightSum > 0 else {
            return (0.07, 0.09, 0.14, true)
        }

        let r = min(1.0, max(0.0, best.rSum / best.weightSum))
        let g = min(1.0, max(0.0, best.gSum / best.weightSum))
        let b = min(1.0, max(0.0, best.bSum / best.weightSum))
        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return (r, g, b, luma < 0.58)
    }

    /// Renders a scaled image whose bottom 38%~52% is progressively blurred (`vImage`) and melted into the dominant color.
    public static func renderBlurredMelt(cgImage: CGImage, maxPixelDimension: Int = 960) -> KinoCoverPaint? {
        let dominant = extractDominantColor(from: cgImage)
        let origW = cgImage.width
        let origH = cgImage.height
        guard origW > 0, origH > 0 else { return nil }

        let scale = min(1.0, Double(maxPixelDimension) / Double(max(origW, origH)))
        let width = max(16, Int((Double(origW) * scale).rounded()))
        let height = max(16, Int((Double(origH) * scale).rounded()))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

        guard let baseCtx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        baseCtx.interpolationQuality = .high
        baseCtx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Generate 4-pass vImageBoxConvolve blurred version at <= 360px (4x faster, 1/4 RAM, smoother melt)
        let blurScale = min(1.0, 360.0 / Double(max(width, height)))
        let blurW = max(16, Int((Double(width) * blurScale).rounded()))
        let blurH = max(16, Int((Double(height) * blurScale).rounded()))
        let blurredCG: CGImage?
        if let blurBaseCtx = CGContext(
            data: nil,
            width: blurW,
            height: blurH,
            bitsPerComponent: 8,
            bytesPerRow: blurW * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) {
            blurBaseCtx.interpolationQuality = .medium
            blurBaseCtx.draw(cgImage, in: CGRect(x: 0, y: 0, width: blurW, height: blurH))
            blurredCG = boxBlurCGImage(baseCtx: blurBaseCtx, width: blurW, height: blurH, colorSpace: colorSpace, bitmapInfo: bitmapInfo)
        } else {
            blurredCG = nil
        }

        // Composite original + progressively masked blur + color melt gradient
        guard let outCtx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
        if let sharp = baseCtx.makeImage() {
            outCtx.draw(sharp, in: fullRect)
        }

        if let blurredCG {
            // Draw blurred image clipped/masked to bottom ~48% with smooth alpha fade
            outCtx.saveGState()
            if let mask = makeVerticalAlphaMask(width: width, height: height, fadeStartFraction: 0.48, fadeEndFraction: 0.14) {
                outCtx.clip(to: fullRect, mask: mask)
                outCtx.draw(blurredCG, in: fullRect)
            }
            outCtx.restoreGState()
        }

        // Linear gradient melt into dominant RGB in bottom 42% (remember CGContext y=0 is bottom)
        let dominantColor = CGColor(
            colorSpace: colorSpace,
            components: [CGFloat(dominant.red), CGFloat(dominant.green), CGFloat(dominant.blue), 1.0]
        )
        let transparentDominant = CGColor(
            colorSpace: colorSpace,
            components: [CGFloat(dominant.red), CGFloat(dominant.green), CGFloat(dominant.blue), 0.0]
        )
        if let dominantColor, let transparentDominant,
           let gradient = CGGradient(
                colorsSpace: colorSpace,
                colors: [dominantColor, dominantColor, transparentDominant] as CFArray,
                locations: [0.0, 0.14, 0.56]
           ) {
            outCtx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: CGFloat(height)),
                options: []
            )
        }

        guard let finalImage = outCtx.makeImage() else { return nil }
        return KinoCoverPaint(image: finalImage, red: dominant.red, green: dominant.green, blue: dominant.blue)
    }

    private static func boxBlurCGImage(
        baseCtx: CGContext,
        width: Int,
        height: Int,
        colorSpace: CGColorSpace,
        bitmapInfo: UInt32
    ) -> CGImage? {
        guard let srcData = baseCtx.data else { return nil }
        let bytesPerRow = baseCtx.bytesPerRow
        let bufferSize = bytesPerRow * height

        guard let tempData = malloc(bufferSize), let dstData = malloc(bufferSize) else {
            return nil
        }
        defer {
            free(tempData)
            free(dstData)
        }

        memcpy(dstData, srcData, bufferSize)

        var bufA = vImage_Buffer(data: dstData, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
        var bufB = vImage_Buffer(data: tempData, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)

        let rawKernel = max(9, min(45, min(width, height) / 14))
        let kernel = UInt32(rawKernel | 1) // Must be odd

        // 4-pass box convolve approximates Gaussian blur at high speed
        for pass in 0..<4 {
            if pass % 2 == 0 {
                vImageBoxConvolve_ARGB8888(&bufA, &bufB, nil, 0, 0, kernel, kernel, nil, vImage_Flags(kvImageEdgeExtend))
            } else {
                vImageBoxConvolve_ARGB8888(&bufB, &bufA, nil, 0, 0, kernel, kernel, nil, vImage_Flags(kvImageEdgeExtend))
            }
        }

        guard let resultCtx = CGContext(
            data: dstData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        return resultCtx.makeImage()
    }

    private static func makeVerticalAlphaMask(
        width: Int,
        height: Int,
        fadeStartFraction: CGFloat,
        fadeEndFraction: CGFloat
    ) -> CGImage? {
        guard let graySpace = CGColorSpace(name: CGColorSpace.linearGray),
              let ctx = CGContext(
                data: nil,
                width: 2,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 2,
                space: graySpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
              ) else {
            return nil
        }
        let opaque = CGColor(gray: 1.0, alpha: 1.0)
        let clear = CGColor(gray: 0.0, alpha: 1.0)
        guard let grad = CGGradient(
            colorsSpace: graySpace,
            colors: [opaque, clear] as CFArray,
            locations: [fadeEndFraction, fadeStartFraction]
        ) else {
            return nil
        }
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: CGFloat(height)), options: [])
        return ctx.makeImage()
    }
}

// MARK: - Full-Bleed Parallax Backdrop Component

/// Full-bleed top hero backdrop with 0.78x scroll parallax, pull-down elastic stretch, and automatic paint resolution.
public struct KinoFullBleedBackdrop: View {
    public let urlString: String
    public var height: CGFloat = 520
    public var scrollOffset: CGFloat = 0
    public var onPaintResolved: ((KinoCoverPaint?) -> Void)?

    @State private var paint: KinoCoverPaint?
    @State private var isLoadingSlow: Bool = false
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var kinoGlassScheme
    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: kinoGlassScheme) }

    public init(
        urlString: String,
        height: CGFloat = 520,
        scrollOffset: CGFloat = 0,
        onPaintResolved: ((KinoCoverPaint?) -> Void)? = nil
    ) {
        self.urlString = urlString
        self.height = height
        self.scrollOffset = scrollOffset
        self.onPaintResolved = onPaintResolved
    }

    public var body: some View {
        let isOffScreen = scrollOffset < -(height + 60)
        let stretch = max(0, scrollOffset)
        let pullScale = height > 0 ? (1.0 + stretch / height) : 1.0
        let parallaxY = scrollOffset < 0 ? scrollOffset * 0.78 : 0

        ZStack {
            if let paint {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .overlay {
                        Image(decorative: paint.image, scale: 1.0, orientation: .up)
                            .resizable()
                            .scaledToFill()
                    }
                    .overlay {
                        if glassTheme == .daylight {
                            // Warm paper dissolve: poster melts organically into warm parchment (`#F5F1E8`) with zero harsh cliff.
                            LinearGradient(
                                stops: [
                                    .init(color: Color(hex: 0xF5F1E8).opacity(0.32), location: 0.0),
                                    .init(color: Color.clear, location: 0.16),
                                    .init(color: Color.clear, location: 0.34),
                                    .init(color: paint.mistColor.opacity(0.68), location: 0.62),
                                    .init(color: Color(hex: 0xF5F1E8).opacity(0.95), location: 0.86),
                                    .init(color: Color(hex: 0xF5F1E8), location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .allowsHitTesting(false)
                        }
                    }
                    .clipped()
                    .transition(.opacity.animation(.easeOut(duration: 0.24)))
            } else {
                LinearGradient(
                    colors: glassTheme == .daylight
                        ? [Color(hex: 0xEAE3D5), Color(hex: 0xF5F1E8)]
                        : [Color(hex: 0x1E1B18), Color(hex: 0x131210)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: height)
                .overlay {
                    if isLoadingSlow {
                        KinoIrisLoader(size: 30)
                    }
                }
            }
        }
        // Pure GPU scale + offset instead of per-frame `.frame(height:)` relayout or view destruction.
        .scaleEffect(pullScale, anchor: .top)
        .offset(y: parallaxY - stretch)
        .opacity(isOffScreen ? 0 : 1)
        .ignoresSafeArea(edges: .top)
        .task(id: urlString) {
            isLoadingSlow = false
            let slowTask = Task {
                try? await Task.sleep(nanoseconds: 300_000_000)
                if !Task.isCancelled && paint == nil {
                    isLoadingSlow = true
                }
            }
            let resolved = await KinoCoverPainter.shared.paint(for: urlString)
            slowTask.cancel()
            isLoadingSlow = false
            withAnimation(.easeOut(duration: 0.26)) {
                paint = resolved
            }
            onPaintResolved?(resolved)
        }
    }
}

// MARK: - Breathing Dots Loading Indicator

/// Soft breathing dot matrix displayed when hero cover artwork takes longer than 0.3s to decode.
public struct KinoBreathingDotsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var canAnimate: Bool { isTabActive && scenePhase == .active && !reduceMotion }
    @Environment(\.kinoIsTabActive) private var isTabActive
    public var color: Color = .white
    @State private var phase: Bool = false

    public init(color: Color = .white) {
        self.color = color
    }

    public var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<4, id: \.self) { index in
                Circle()
                    .fill(color.opacity(reduceMotion ? 0.72 : (phase ? 0.75 : 0.22)))
                    .frame(width: 7, height: 7)
                    .scaleEffect(reduceMotion ? 1 : (phase ? 1.10 : 0.82))
                    .animation(
                        phase
                            ? .easeInOut(duration: 0.75)
                                .repeatForever(autoreverses: true)
                                .delay(Double(index) * 0.14)
                            : .linear(duration: 0.01),
                        value: phase
                    )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("加载中")
        .onAppear { phase = canAnimate }
        .onChange(of: canAnimate) { active in phase = active }
        .onDisappear { phase = false }
    }
}
