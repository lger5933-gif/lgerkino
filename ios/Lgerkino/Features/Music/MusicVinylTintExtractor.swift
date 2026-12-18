import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Translucent Smoky Colored Vinyl Tint Extractor
// Extracts the dominant album cover color off-main-thread, darkened & desaturated for warm smoky vinyl elegance.
// Fallback: warm dark charcoal (#2D2926) when cover is unavailable or achromatic.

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

final class MusicVinylTintExtractor: @unchecked Sendable {
    static let shared = MusicVinylTintExtractor()

    private let lock = NSLock()
    private var cache: [String: SmokyVinylTint] = [:]

    private init() {}

    func cachedTint(for key: String) -> SmokyVinylTint? {
        guard !key.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return cache[key]
    }

    #if canImport(UIKit)
    /// Extracts (or returns cached) darkened & desaturated smoky vinyl tint from a cover image off-main-thread.
    func extractTint(for key: String, image: UIImage) async -> SmokyVinylTint {
        if let existing = cachedTint(for: key) {
            return existing
        }

        let computed: SmokyVinylTint = await Task.detached(priority: .utility) {
            Self.computeSmokyTint(from: image)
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

    private static func computeSmokyTint(from image: UIImage) -> SmokyVinylTint {
        guard let cgImage = image.cgImage else {
            return .warmCharcoalFallback
        }

        let side = 24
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
            return .warmCharcoalFallback
        }

        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var weightedR: Double = 0
        var weightedG: Double = 0
        var weightedB: Double = 0
        var totalWeight: Double = 0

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

            // Skip stark white borders/paper and pitch-black corners so the artwork's true pigment dominates
            if luma > 0.93 && sat < 0.12 { continue }
            if luma < 0.06 { continue }

            // Favor chromatic midtones while still respecting muted editorial covers
            let midtoneBias = 1.0 - abs(luma - 0.52) * 0.75
            let weight = max(0.08, (0.35 + sat * 1.65) * max(0.25, midtoneBias))
            weightedR += r * weight
            weightedG += g * weight
            weightedB += b * weight
            totalWeight += weight
        }

        guard totalWeight > 0.01 else {
            return .warmCharcoalFallback
        }

        let avgR = weightedR / totalWeight
        let avgG = weightedG / totalWeight
        let avgB = weightedB / totalWeight

        var h: CGFloat = 0
        var s: CGFloat = 0
        var v: CGFloat = 0
        var a: CGFloat = 0
        UIColor(red: avgR, green: avgG, blue: avgB, alpha: 1.0)
            .getHue(&h, saturation: &s, brightness: &v, alpha: &a)

        // Near-grayscale cover -> warm smoky dark charcoal
        if s < 0.07 {
            return .warmCharcoalFallback
        }

        // Darken & desaturate into a refined translucent smoky colored vinyl tone
        // (e.g. mint-green cover -> smoky deep sage/bottle-green matching the editorial listening room aesthetic)
        let smokySat = min(0.42, max(0.18, s * 0.62))
        let smokyBri = min(0.35, max(0.22, 0.24 + v * 0.11))

        let smokyUIColor = UIColor(hue: h, saturation: smokySat, brightness: smokyBri, alpha: 1.0)
        var outR: CGFloat = 0
        var outG: CGFloat = 0
        var outB: CGFloat = 0
        var outA: CGFloat = 0
        smokyUIColor.getRed(&outR, green: &outG, blue: &outB, alpha: &outA)

        return SmokyVinylTint(red: Double(outR), green: Double(outG), blue: Double(outB))
    }
    #endif
}
