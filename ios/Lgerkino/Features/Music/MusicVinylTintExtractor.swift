import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Translucent Smoky Vinyl Tint & K-Means Desaturated Cover Ambient Wash Extractor
// Extracts dominant album cover pigments off-main-thread via lightweight K-Means clustering:
//   1. `SmokyVinylTint`: darkened, smoky translucent tint for the physical LP disc.
//   2. `MusicAmbientWashTint`: strictly clamped to S <= 0.22 (22%) for the 14% top ambient wash & cover shadow.
// Fallback: warm parchment / charcoal tones when cover is unavailable or achromatic.

struct SmokyVinylTint: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    /// Warm dark charcoal fallback when no cover image is available yet.
    static let warmCharcoalFallback = SmokyVinylTint(red: 0.184, green: 0.168, blue: 0.156)

    /// Slightly brighter inner translucent smoky body.
    var innerColor: Color {
        Color(
            red: min(1.0, red * 1.18),
            green: min(1.0, green * 1.18),
            blue: min(1.0, blue * 1.18)
        )
    }

    /// Primary smoky translucent vinyl mid-surface.
    var midColor: Color {
        Color(red: red, green: green, blue: blue)
    }

    /// Deepened outer groove edge for realistic colored-vinyl depth.
    var edgeColor: Color {
        Color(
            red: red * 0.72,
            green: green * 0.72,
            blue: blue * 0.72
        )
    }
}

/// Desaturated album cover wash tint with HSV saturation strictly clamped to <= 0.22 (22%).
struct MusicAmbientWashTint: Equatable, Sendable {
    /// Hue in 0...1
    let hue: Double
    /// Saturation strictly clamped to 0...0.22
    let saturation: Double
    /// RGB components already computed with clamped saturation (light/editorial neutral base).
    let red: Double
    let green: Double
    let blue: Double
    /// True when the source cover was near-grayscale or unavailable.
    let isAchromaticFallback: Bool

    /// Warm parchment fallback (light canvas) / subtle warm bronze-charcoal (dark canvas).
    static let warmParchmentFallback = MusicAmbientWashTint(
        hue: 0.10,
        saturation: 0.12,
        red: 0.76,
        green: 0.70,
        blue: 0.62,
        isAchromaticFallback: true
    )

    /// Color tuned for the music stage's top ambient wash (strictly S <= 0.22; caller applies ~0.14 opacity).
    func ambientWashColor(isDark: Bool) -> Color {
        if isAchromaticFallback {
            return isDark
                ? Color(red: 0.36, green: 0.32, blue: 0.28)
                : Color(red: 0.80, green: 0.74, blue: 0.65)
        }
        return Color(red: red, green: green, blue: blue)
    }

    /// Soft cover-tinted ambient shadow color for the physical album jacket.
    func jacketAmbientShadowColor(isDark: Bool) -> Color {
        if isAchromaticFallback {
            return isDark
                ? Color.black.opacity(0.50)
                : Color(red: 0.18, green: 0.15, blue: 0.12).opacity(0.18)
        }
        let darken: Double = isDark ? 0.36 : 0.48
        return Color(
            red: red * darken,
            green: green * darken,
            blue: blue * darken
        )
        .opacity(isDark ? 0.48 : 0.22)
    }
}

struct FluidMeshColorQuad: Equatable, Sendable {
    let c0: (r: Double, g: Double, b: Double)
    let c1: (r: Double, g: Double, b: Double)
    let c2: (r: Double, g: Double, b: Double)
    let c3: (r: Double, g: Double, b: Double)

    static func == (lhs: FluidMeshColorQuad, rhs: FluidMeshColorQuad) -> Bool {
        lhs.c0 == rhs.c0 && lhs.c1 == rhs.c1 && lhs.c2 == rhs.c2 && lhs.c3 == rhs.c3
    }

    /// Deep nocturnal cinema fallback when artwork is absent or near-achromatic.
    static let obsidianCinemaFallback = FluidMeshColorQuad(
        c0: (0.17, 0.12, 0.14),
        c1: (0.11, 0.15, 0.21),
        c2: (0.24, 0.14, 0.11),
        c3: (0.08, 0.09, 0.12)
    )
}

struct MusicExtractedPalette: Equatable, Sendable {
    let vinyl: SmokyVinylTint
    let ambientWash: MusicAmbientWashTint
    let fluidMesh: FluidMeshColorQuad

    static let fallback = MusicExtractedPalette(
        vinyl: .warmCharcoalFallback,
        ambientWash: .warmParchmentFallback,
        fluidMesh: .obsidianCinemaFallback
    )
}

final class MusicVinylTintExtractor: @unchecked Sendable {
    static let shared = MusicVinylTintExtractor()

    private let lock = NSLock()
    private var cache: [String: MusicExtractedPalette] = [:]

    private init() {}

    func cachedTint(for key: String) -> SmokyVinylTint? {
        cachedPalette(for: key)?.vinyl
    }

    func cachedAmbientWash(for key: String) -> MusicAmbientWashTint? {
        cachedPalette(for: key)?.ambientWash
    }

    func cachedFluidMesh(for key: String) -> FluidMeshColorQuad? {
        cachedPalette(for: key)?.fluidMesh
    }

    func cachedPalette(for key: String) -> MusicExtractedPalette? {
        guard !key.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return cache[key]
    }

    #if canImport(UIKit)
    /// Extracts (or returns cached) smoky vinyl tint from a cover image off-main-thread.
    func extractTint(for key: String, image: UIImage) async -> SmokyVinylTint {
        let palette = await extractPalette(for: key, image: image)
        return palette.vinyl
    }

    /// Extracts (or returns cached) full cover palette (smoky vinyl + S<=0.22 K-Means ambient wash) off-main-thread.
    func extractPalette(for key: String, image: UIImage) async -> MusicExtractedPalette {
        if let existing = cachedPalette(for: key) {
            return existing
        }

        let computed: MusicExtractedPalette = await Task.detached(priority: .utility) {
            Self.computePalette(from: image)
        }.value

        if !key.isEmpty {
            lock.lock()
            if cache.count > 240 {
                cache.removeAll(keepingCapacity: true)
            }
            cache[key] = computed
            lock.unlock()
        }
        return computed
    }

    private struct RGBSample {
        let r: Double
        let g: Double
        let b: Double
        let weight: Double
    }

    private struct ClusterCenter {
        var r: Double
        var g: Double
        var b: Double
    }

    private static func computePalette(from image: UIImage) -> MusicExtractedPalette {
        guard let cgImage = image.cgImage else {
            return .fallback
        }

        let side = 28
        let bytesPerRow = side * 4
        var pixels = [UInt8](repeating: 0, count: side * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return .fallback
        }

        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var samples: [RGBSample] = []
        samples.reserveCapacity(side * side)

        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[idx + 3]) / 255.0
            guard alpha > 0.2 else { continue }

            let r = Double(pixels[idx]) / 255.0
            let g = Double(pixels[idx + 1]) / 255.0
            let b = Double(pixels[idx + 2]) / 255.0

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let delta = maxC - minC
            let sat = maxC > 0.001 ? delta / maxC : 0.0
            let luma = 0.299 * r + 0.587 * g + 0.114 * b

            // Skip stark white borders/paper and pitch-black corners so true artwork pigment dominates
            if luma > 0.93 && sat < 0.12 { continue }
            if luma < 0.05 { continue }

            // Favor chromatic midtones while still respecting muted editorial covers
            let midtoneBias = 1.0 - abs(luma - 0.52) * 0.72
            let weight = max(0.08, (0.35 + sat * 1.55) * max(0.25, midtoneBias))
            samples.append(RGBSample(r: r, g: g, b: b, weight: weight))
        }

        guard !samples.isEmpty else {
            return .fallback
        }

        let clusterResult = runLightweightKMeans(samples: samples, k: 4, iterations: 6)
        let dominantRGB = clusterResult.dominant
        let fluidMesh = buildFluidMeshQuad(from: clusterResult.orderedCenters)

        var h: CGFloat = 0
        var s: CGFloat = 0
        var v: CGFloat = 0
        var a: CGFloat = 0
        UIColor(red: dominantRGB.r, green: dominantRGB.g, blue: dominantRGB.b, alpha: 1.0)
            .getHue(&h, saturation: &s, brightness: &v, alpha: &a)

        // Near-grayscale cover -> warm smoky charcoal vinyl + warm parchment wash fallback
        if s < 0.07 {
            return MusicExtractedPalette(
                vinyl: .warmCharcoalFallback,
                ambientWash: .warmParchmentFallback,
                fluidMesh: fluidMesh
            )
        }

        // 1. Smoky translucent colored vinyl tint
        let smokySat = min(0.42, max(0.18, s * 0.62))
        let smokyBri = min(0.35, max(0.22, 0.24 + v * 0.11))
        let smokyUIColor = UIColor(hue: h, saturation: smokySat, brightness: smokyBri, alpha: 1.0)
        var vR: CGFloat = 0
        var vG: CGFloat = 0
        var vB: CGFloat = 0
        var vA: CGFloat = 0
        smokyUIColor.getRed(&vR, green: &vG, blue: &vB, alpha: &vA)
        let vinylTint = SmokyVinylTint(red: Double(vR), green: Double(vG), blue: Double(vB))

        // 2. Ambient wash pigment — saturation STRICTLY clamped to S <= 0.22 (22%)
        let clampedWashSat = min(0.22, max(0.04, Double(s) * 0.46))
        let washBri = min(0.84, max(0.56, 0.58 + Double(v) * 0.24))
        let washUIColor = UIColor(
            hue: h,
            saturation: CGFloat(clampedWashSat),
            brightness: CGFloat(washBri),
            alpha: 1.0
        )
        var wR: CGFloat = 0
        var wG: CGFloat = 0
        var wB: CGFloat = 0
        var wA: CGFloat = 0
        washUIColor.getRed(&wR, green: &wG, blue: &wB, alpha: &wA)
        let ambientTint = MusicAmbientWashTint(
            hue: Double(h),
            saturation: clampedWashSat,
            red: Double(wR),
            green: Double(wG),
            blue: Double(wB),
            isAchromaticFallback: false
        )

        return MusicExtractedPalette(vinyl: vinylTint, ambientWash: ambientTint, fluidMesh: fluidMesh)
    }

    /// Deepens luminance and purifies hue/saturation across 4 dominant clusters for the Metal 3x3 Fluid Mesh.
    private static func buildFluidMeshQuad(from centers: [(r: Double, g: Double, b: Double)]) -> FluidMeshColorQuad {
        guard !centers.isEmpty else { return .obsidianCinemaFallback }

        func purify(_ rgb: (r: Double, g: Double, b: Double), brightnessRange: ClosedRange<Double>, minSat: Double) -> (r: Double, g: Double, b: Double) {
            var h: CGFloat = 0
            var s: CGFloat = 0
            var v: CGFloat = 0
            var a: CGFloat = 0
            UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
                .getHue(&h, saturation: &s, brightness: &v, alpha: &a)
            let sat: CGFloat = s < 0.06
                ? 0.14
                : CGFloat(min(0.84, max(minSat, Double(s) * 1.18)))
            let bri = CGFloat(min(brightnessRange.upperBound, max(brightnessRange.lowerBound, Double(v) * 0.44 + brightnessRange.lowerBound * 0.55)))
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            UIColor(hue: h, saturation: sat, brightness: bri, alpha: 1.0)
                .getRed(&r, green: &g, blue: &b, alpha: &a)
            return (Double(r), Double(g), Double(b))
        }

        let c0Raw = centers[0]
        let c1Raw = centers.count > 1 ? centers[1] : centers[0]
        let c2Raw = centers.count > 2 ? centers[2] : c1Raw
        let c3Raw = centers.count > 3 ? centers[3] : c0Raw

        return FluidMeshColorQuad(
            c0: purify(c0Raw, brightnessRange: 0.22...0.40, minSat: 0.44),
            c1: purify(c1Raw, brightnessRange: 0.16...0.34, minSat: 0.38),
            c2: purify(c2Raw, brightnessRange: 0.20...0.36, minSat: 0.42),
            c3: purify(c3Raw, brightnessRange: 0.09...0.20, minSat: 0.28)
        )
    }

    /// Deterministic lightweight K-Means clustering over weighted RGB samples.
    /// Returns the winning dominant cluster plus all clusters ranked by mass × chromatic richness.
    private static func runLightweightKMeans(
        samples: [RGBSample],
        k: Int,
        iterations: Int
    ) -> (dominant: (r: Double, g: Double, b: Double), orderedCenters: [(r: Double, g: Double, b: Double)]) {
        let clusterCount = max(1, min(k, samples.count))
        var centers: [ClusterCenter] = []
        centers.reserveCapacity(clusterCount)

        // Deterministic evenly-spaced seeding across samples
        for i in 0..<clusterCount {
            let sampleIndex = (i * samples.count) / clusterCount
            let s = samples[sampleIndex]
            centers.append(ClusterCenter(r: s.r, g: s.g, b: s.b))
        }

        var sumR = [Double](repeating: 0, count: clusterCount)
        var sumG = [Double](repeating: 0, count: clusterCount)
        var sumB = [Double](repeating: 0, count: clusterCount)
        var sumW = [Double](repeating: 0, count: clusterCount)

        for _ in 0..<iterations {
            for i in 0..<clusterCount {
                sumR[i] = 0
                sumG[i] = 0
                sumB[i] = 0
                sumW[i] = 0
            }

            for sample in samples {
                var bestIdx = 0
                var bestDist = Double.greatestFiniteMagnitude
                for i in 0..<clusterCount {
                    let dr = sample.r - centers[i].r
                    let dg = sample.g - centers[i].g
                    let db = sample.b - centers[i].b
                    let dist = dr * dr + dg * dg + db * db
                    if dist < bestDist {
                        bestDist = dist
                        bestIdx = i
                    }
                }
                sumR[bestIdx] += sample.r * sample.weight
                sumG[bestIdx] += sample.g * sample.weight
                sumB[bestIdx] += sample.b * sample.weight
                sumW[bestIdx] += sample.weight
            }

            for i in 0..<clusterCount {
                if sumW[i] > 0.0001 {
                    centers[i].r = sumR[i] / sumW[i]
                    centers[i].g = sumG[i] / sumW[i]
                    centers[i].b = sumB[i] / sumW[i]
                }
            }
        }

        // Rank clusters balancing coverage mass and chromatic richness
        var scored: [(score: Double, center: (r: Double, g: Double, b: Double))] = []
        scored.reserveCapacity(clusterCount)
        for i in 0..<clusterCount where sumW[i] > 0.0001 {
            let c = centers[i]
            let maxC = max(c.r, max(c.g, c.b))
            let minC = min(c.r, min(c.g, c.b))
            let sat = maxC > 0.001 ? (maxC - minC) / maxC : 0.0
            let luma = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
            let balanceFactor = 1.0 - abs(luma - 0.50) * 0.45
            let score = sumW[i] * (0.62 + sat * 1.15) * max(0.35, balanceFactor)
            scored.append((score, (c.r, c.g, c.b)))
        }
        scored.sort { $0.score > $1.score }
        let ordered = scored.map(\.center)
        let dominant = ordered.first ?? (centers[0].r, centers[0].g, centers[0].b)
        return (dominant, ordered)
    }
    #endif
}
