import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Rating Site Geometry & Vector Logo Cache (120Hz Zero-Frame-Drop Badges)

public extension DiscoverRatingValue.Site {
    var badgeShape: (aspect: CGFloat, heightFactor: CGFloat) {
        switch self {
        case .douban: return (1.0, 0.94)
        case .bangumi: return (1.08, 0.96)
        case .imdb: return (1.98, 0.92)
        case .tmdb: return (2.25, 0.84)
        case .trakt: return (1.0, 0.96)
        case .metacritic: return (1.0, 1.0)
        case .letterboxd: return (2.4, 0.62)
        case .tomatometer: return (1.0, 1.0)
        case .popcornmeter: return (0.82, 1.02)
        }
    }

    var cacheKey: String {
        switch self {
        case .douban: return "douban"
        case .bangumi: return "bangumi"
        case .imdb: return "imdb"
        case .tmdb: return "tmdb"
        case .trakt: return "trakt"
        case .metacritic: return "metacritic"
        case .letterboxd: return "letterboxd"
        case .tomatometer(let fresh): return fresh ? "tomato_fresh" : "tomato_rotten"
        case .popcornmeter(let upright): return upright ? "popcorn_up" : "popcorn_spilled"
        }
    }
}

#if canImport(UIKit)
@MainActor
public enum KinoRatingLogoCache {
    private static var cache: [String: UIImage] = [:]

    public static func image(for site: DiscoverRatingValue.Site, size: CGSize, scale: CGFloat, editorial: Bool = true) -> UIImage {
        let modeSuffix = editorial ? "_ed" : "_clr"
        let key = "\(site.cacheKey)\(modeSuffix)_\(Int((size.width * 10).rounded()))x\(Int((size.height * 10).rounded()))@\(Int(scale))"
        if let hit = cache[key] {
            return hit
        }
        guard size.width > 0, size.height > 0 else { return UIImage() }

        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = max(1, scale)
        format.opaque = false

        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            draw(site: site, in: rect, context: ctx.cgContext, editorial: editorial)
        }
        cache[key] = rendered
        return rendered
    }

    private static func draw(site: DiscoverRatingValue.Site, in rect: CGRect, context: CGContext, editorial: Bool) {
        let w = rect.width
        let h = rect.height
        let charcoal = UIColor(red: 0x2B / 255.0, green: 0x27 / 255.0, blue: 0x23 / 255.0, alpha: 0.92)
        let warmIvory = UIColor(red: 0xFB / 255.0, green: 0xF9 / 255.0, blue: 0xF4 / 255.0, alpha: 1.0)
        let mutedCinnabar = UIColor(red: 0xB8 / 255.0, green: 0x4A / 255.0, blue: 0x32 / 255.0, alpha: 0.92)
        let mutedStone = UIColor(red: 0x6E / 255.0, green: 0x73 / 255.0, blue: 0x68 / 255.0, alpha: 0.92)

        switch site {
        case .douban:
            // Restrained editorial warm-charcoal stamp (no fluorescent green)
            let bg = UIBezierPath(roundedRect: rect, cornerRadius: h * 0.24)
            (editorial ? charcoal : UIColor(red: 0.0, green: 0.71, blue: 0.11, alpha: 1.0)).setFill()
            bg.fill()
            drawCenteredGlyph("豆", in: rect, font: .systemFont(ofSize: h * 0.68, weight: .bold), color: warmIvory)

        case .bangumi:
            let tvColor = editorial
                ? UIColor(red: 0x9C / 255.0, green: 0x6E / 255.0, blue: 0x68 / 255.0, alpha: 1.0)
                : UIColor(red: 0.94, green: 0.57, blue: 0.60, alpha: 1.0)
            tvColor.setStroke()
            tvColor.setFill()
            let strokeW = max(1.1, h * 0.11)
            let bodyRect = CGRect(x: strokeW * 0.6, y: h * 0.22, width: w - strokeW * 1.2, height: h * 0.72)
            let tvPath = UIBezierPath(roundedRect: bodyRect, cornerRadius: h * 0.20)
            tvPath.lineWidth = strokeW
            tvPath.stroke()

            let ant = UIBezierPath()
            ant.lineWidth = strokeW
            ant.lineCapStyle = .round
            ant.move(to: CGPoint(x: w * 0.34, y: h * 0.22))
            ant.addLine(to: CGPoint(x: w * 0.24, y: h * 0.06))
            ant.move(to: CGPoint(x: w * 0.66, y: h * 0.22))
            ant.addLine(to: CGPoint(x: w * 0.76, y: h * 0.06))
            ant.stroke()

            let eyeY = bodyRect.midY - h * 0.04
            let eyeSize = max(1.2, h * 0.13)
            UIBezierPath(ovalIn: CGRect(x: w * 0.31 - eyeSize / 2, y: eyeY, width: eyeSize, height: eyeSize)).fill()
            UIBezierPath(ovalIn: CGRect(x: w * 0.69 - eyeSize / 2, y: eyeY, width: eyeSize, height: eyeSize)).fill()

        case .imdb:
            let bg = UIBezierPath(roundedRect: rect, cornerRadius: h * 0.22)
            if editorial {
                UIColor(red: 0x8F / 255.0, green: 0x76 / 255.0, blue: 0x48 / 255.0, alpha: 0.94).setFill()
                bg.fill()
                drawCenteredGlyph("IMDb", in: rect, font: .systemFont(ofSize: h * 0.64, weight: .black), color: warmIvory)
            } else {
                UIColor(red: 0.96, green: 0.77, blue: 0.09, alpha: 1.0).setFill()
                bg.fill()
                drawCenteredGlyph("IMDb", in: rect, font: .systemFont(ofSize: h * 0.64, weight: .black), color: .black)
            }

        case .tmdb:
            if editorial {
                let bg = UIBezierPath(roundedRect: rect.insetBy(dx: 0, dy: h * 0.04), cornerRadius: h * 0.25)
                UIColor(red: 0x3E / 255.0, green: 0x52 / 255.0, blue: 0x59 / 255.0, alpha: 0.92).setFill()
                bg.fill()
                drawCenteredGlyph("TMDB", in: rect.insetBy(dx: 0, dy: h * 0.04), font: .systemFont(ofSize: h * 0.50, weight: .heavy), color: warmIvory)
            } else {
                let lowerRect = rect.offsetBy(dx: 0, dy: h * 0.12)
                let lower = UIBezierPath(roundedRect: lowerRect, cornerRadius: h * 0.25)
                UIColor(red: 0.01, green: 0.55, blue: 0.69, alpha: 0.72).setFill()
                lower.fill()

                let bg = UIBezierPath(roundedRect: rect.insetBy(dx: 0, dy: h * 0.04), cornerRadius: h * 0.25)
                if let grad = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [
                        UIColor(red: 0.48, green: 0.87, blue: 0.58, alpha: 1.0).cgColor,
                        UIColor(red: 0.00, green: 0.72, blue: 0.88, alpha: 1.0).cgColor
                    ] as CFArray,
                    locations: [0.0, 1.0]
                ) {
                    context.saveGState()
                    bg.addClip()
                    context.drawLinearGradient(grad, start: .zero, end: CGPoint(x: w, y: h), options: [])
                    context.restoreGState()
                }
                drawCenteredGlyph("TMDB", in: rect.insetBy(dx: 0, dy: h * 0.04), font: .systemFont(ofSize: h * 0.50, weight: .heavy), color: UIColor(red: 0.03, green: 0.16, blue: 0.24, alpha: 1.0))
            }

        case .trakt:
            let bg = UIBezierPath(roundedRect: rect, cornerRadius: h * 0.25)
            if editorial {
                UIColor(red: 0x5A / 255.0, green: 0x4A / 255.0, blue: 0x58 / 255.0, alpha: 0.92).setFill()
                bg.fill()
            } else if let grad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor(red: 0.62, green: 0.26, blue: 0.78, alpha: 1.0).cgColor,
                    UIColor(red: 0.90, green: 0.22, blue: 0.48, alpha: 1.0).cgColor
                ] as CFArray,
                locations: [0.0, 1.0]
            ) {
                context.saveGState()
                bg.addClip()
                context.drawLinearGradient(grad, start: .zero, end: CGPoint(x: w, y: h), options: [])
                context.restoreGState()
            }
            let inset = rect.insetBy(dx: h * 0.12, dy: h * 0.12)
            let frame = UIBezierPath(roundedRect: inset, cornerRadius: h * 0.18)
            frame.lineWidth = max(0.8, h * 0.06)
            warmIvory.withAlphaComponent(0.92).setStroke()
            frame.stroke()
            let check = UIBezierPath()
            check.lineWidth = max(1.1, h * 0.11)
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            check.move(to: CGPoint(x: w * 0.30, y: h * 0.52))
            check.addLine(to: CGPoint(x: w * 0.44, y: h * 0.66))
            check.addLine(to: CGPoint(x: w * 0.71, y: h * 0.36))
            warmIvory.setStroke()
            check.stroke()

        case .metacritic:
            let bg = UIBezierPath(ovalIn: rect)
            charcoal.setFill()
            bg.fill()
            let ring = UIBezierPath(ovalIn: rect.insetBy(dx: h * 0.06, dy: h * 0.06))
            ring.lineWidth = max(1.0, h * 0.10)
            (editorial ? UIColor(red: 0xA8 / 255.0, green: 0x8F / 255.0, blue: 0x5A / 255.0, alpha: 1.0) : UIColor(red: 1.0, green: 0.80, blue: 0.20, alpha: 1.0)).setStroke()
            ring.stroke()
            drawCenteredGlyph("m", in: rect.offsetBy(dx: 0, dy: -h * 0.03), font: .systemFont(ofSize: h * 0.62, weight: .black), color: warmIvory)

        case .letterboxd:
            let dotW = h * 0.92
            let cy = (h - dotW) / 2
            let colors: [UIColor] = editorial
                ? [
                    mutedCinnabar,
                    UIColor(red: 0x6D / 255.0, green: 0x7F / 255.0, blue: 0x6B / 255.0, alpha: 0.92),
                    UIColor(red: 0x5C / 255.0, green: 0x73 / 255.0, blue: 0x82 / 255.0, alpha: 0.92)
                ]
                : [
                    UIColor(red: 1.0, green: 0.50, blue: 0.0, alpha: 0.95),
                    UIColor(red: 0.0, green: 0.88, blue: 0.33, alpha: 0.95),
                    UIColor(red: 0.25, green: 0.74, blue: 0.96, alpha: 0.95)
                ]
            let xs: [CGFloat] = [0, (w - dotW) / 2, w - dotW]
            for i in 0..<3 {
                colors[i].setFill()
                UIBezierPath(ovalIn: CGRect(x: xs[i], y: cy, width: dotW, height: dotW)).fill()
            }

        case .tomatometer(let fresh):
            if fresh {
                (editorial ? mutedStone : UIColor(red: 0.22, green: 0.74, blue: 0.22, alpha: 1.0)).setFill()
                let stem = UIBezierPath()
                stem.lineWidth = max(1.0, h * 0.10)
                stem.lineCapStyle = .round
                stem.move(to: CGPoint(x: w * 0.50, y: h * 0.17))
                stem.addLine(to: CGPoint(x: w * 0.50, y: h * 0.02))
                stem.stroke()

                let leaf = UIBezierPath()
                leaf.move(to: CGPoint(x: w * 0.49, y: h * 0.11))
                leaf.addLine(to: CGPoint(x: w * 0.70, y: h * 0.04))
                leaf.addLine(to: CGPoint(x: w * 0.64, y: h * 0.19))
                leaf.close()
                leaf.fill()

                (editorial ? mutedCinnabar : UIColor(red: 0.98, green: 0.20, blue: 0.04, alpha: 1.0)).setFill()
                UIBezierPath(ovalIn: CGRect(x: w * 0.08, y: h * 0.18, width: w * 0.84, height: h * 0.78)).fill()
                UIColor.white.withAlphaComponent(0.24).setFill()
                UIBezierPath(ovalIn: CGRect(x: w * 0.22, y: h * 0.28, width: w * 0.20, height: h * 0.16)).fill()
            } else {
                (editorial ? mutedStone : UIColor(red: 0.04, green: 0.78, blue: 0.33, alpha: 1.0)).setFill()
                UIBezierPath(ovalIn: CGRect(x: w * 0.10, y: h * 0.16, width: w * 0.80, height: h * 0.72)).fill()
            }

        case .popcornmeter(let upright):
            let cupColor = editorial
                ? (upright ? mutedCinnabar : mutedStone)
                : (upright ? UIColor(red: 0.94, green: 0.24, blue: 0.20, alpha: 1.0) : UIColor(red: 0.35, green: 0.72, blue: 0.32, alpha: 1.0))
            (editorial ? UIColor(red: 0xD2 / 255.0, green: 0xC2 / 255.0, blue: 0x9E / 255.0, alpha: 1.0) : UIColor(red: 1.0, green: 0.85, blue: 0.34, alpha: 1.0)).setFill()
            UIBezierPath(ovalIn: CGRect(x: w * 0.14, y: h * 0.04, width: w * 0.72, height: h * 0.36)).fill()
            cupColor.setFill()
            let cup = UIBezierPath()
            cup.move(to: CGPoint(x: w * 0.14, y: h * 0.34))
            cup.addLine(to: CGPoint(x: w * 0.86, y: h * 0.34))
            cup.addLine(to: CGPoint(x: w * 0.74, y: h * 0.96))
            cup.addLine(to: CGPoint(x: w * 0.26, y: h * 0.96))
            cup.close()
            cup.fill()

            warmIvory.withAlphaComponent(0.74).setStroke()
            let stripes = UIBezierPath()
            stripes.lineWidth = max(0.65, h * 0.045)
            stripes.move(to: CGPoint(x: w * 0.36, y: h * 0.36))
            stripes.addLine(to: CGPoint(x: w * 0.30, y: h * 0.92))
            stripes.move(to: CGPoint(x: w * 0.52, y: h * 0.36))
            stripes.addLine(to: CGPoint(x: w * 0.50, y: h * 0.94))
            stripes.move(to: CGPoint(x: w * 0.68, y: h * 0.36))
            stripes.addLine(to: CGPoint(x: w * 0.72, y: h * 0.92))
            stripes.stroke()
        }
    }

    private static func drawCenteredGlyph(_ text: String, in rect: CGRect, font: UIFont, color: UIColor) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let ns = text as NSString
        let size = ns.size(withAttributes: attrs)
        let origin = CGPoint(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2
        )
        ns.draw(at: origin, withAttributes: attrs)
    }
}
#endif

// MARK: - Single Rating Badge

public struct KinoRatingBadge: View {
    public let value: DiscoverRatingValue
    public let size: CGFloat
    public var editorial: Bool = true

    #if canImport(UIKit)
    @Environment(\.displayScale) private var displayScale
    #endif

    public init(value: DiscoverRatingValue, size: CGFloat = 12, editorial: Bool = true) {
        self.value = value
        self.size = size
        self.editorial = editorial
    }

    public var body: some View {
        let shape = value.site.badgeShape
        let logoW = size * shape.heightFactor * shape.aspect
        let logoH = size * shape.heightFactor

        HStack(spacing: size * 0.28) {
            #if canImport(UIKit)
            Image(uiImage: KinoRatingLogoCache.image(for: value.site, size: CGSize(width: logoW, height: logoH), scale: displayScale, editorial: editorial))
                .resizable()
                .frame(width: logoW, height: logoH)
                .frame(height: size)
            #else
            Circle()
                .fill(Color.white.opacity(0.65))
                .frame(width: logoW, height: logoH)
                .frame(height: size)
            #endif

            Text(value.score)
                .font(KinoTheme.Typography.monoMeta(size: size * 0.92, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.label)
    }
}

// MARK: - Horizontal Adaptive Rating Badge Row

/// Fits as many rating badges as possible on a single line (`ViewThatFits`), dropping lowest-priority trailing items cleanly.
public struct KinoRatingBadgeRow: View {
    public let values: [DiscoverRatingValue]
    public var size: CGFloat = 12
    public var limit: Int = .max
    public var onPicture: Bool = false
    public var editorial: Bool = true

    public init(
        values: [DiscoverRatingValue],
        size: CGFloat = 12,
        limit: Int = .max,
        onPicture: Bool = false,
        editorial: Bool = true
    ) {
        self.values = values
        self.size = size
        self.limit = limit
        self.onPicture = onPicture
        self.editorial = editorial
    }

    public var body: some View {
        let shown = Array(values.prefix(max(0, limit)))
        if !shown.isEmpty {
            let row = Group {
                if shown.count == 1 {
                    KinoRatingBadge(value: shown[0], size: size, editorial: editorial)
                } else {
                    ViewThatFits(in: .horizontal) {
                        ForEach((1...shown.count).reversed(), id: \.self) { count in
                            HStack(spacing: size * 0.62) {
                                ForEach(shown.prefix(count)) { badgeValue in
                                    KinoRatingBadge(value: badgeValue, size: size, editorial: editorial)
                                }
                            }
                        }
                    }
                }
            }
            .accessibilityElement(children: .combine)

            if onPicture {
                // Restrained obsidian monochrome frosted pill (zero-blur for 120Hz scrolling shelves).
                row
                    .environment(\.colorScheme, .dark)
                    .foregroundStyle(Color(hex: 0xF4F0E8))
                    .padding(.horizontal, max(9, size * 0.80))
                    .padding(.vertical, max(4.5, size * 0.42))
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color(hex: 0x1A1816).opacity(0.76))
                    )
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                    }
            } else {
                row
            }
        }
    }
}

// MARK: - Poster Card Second-Line Facts + Badges

/// Renders compact card facts alongside rating badges (`2026 · [豆瓣] 8.3` or `今日放送 · [Bangumi] 7.2`) without wrapping.
public struct KinoCardFactsLine: View {
    public let facts: [String]
    public let values: [DiscoverRatingValue]
    public var size: CGFloat = 11
    public var firstFactOnly: Bool = false
    public var factsColor: Color = .secondary
    public var badgeColor: Color = .primary.opacity(0.85)
    public var keepsFacts: Bool = false

    public init(
        facts: [String],
        values: [DiscoverRatingValue],
        size: CGFloat = 11,
        firstFactOnly: Bool = false,
        factsColor: Color = .secondary,
        badgeColor: Color = .primary.opacity(0.85),
        keepsFacts: Bool = false
    ) {
        self.facts = facts
        self.values = values
        self.size = size
        self.firstFactOnly = firstFactOnly
        self.factsColor = factsColor
        self.badgeColor = badgeColor
        self.keepsFacts = keepsFacts
    }

    public var body: some View {
        let primaryBadge = values.first
        let cleaned = facts.filter { !$0.isEmpty }
        let shownFacts = (firstFactOnly && primaryBadge != nil) ? Array(cleaned.prefix(1)) : cleaned

        // Single-pass zero-backtracking layout (eliminates 5-6 branch `ViewThatFits` multi-pass
        // measurement on every scrolling poster card across Discover, Calendar, and SeeAll grids).
        HStack(spacing: size * 0.38) {
            if !shownFacts.isEmpty {
                factsText(primaryBadge == nil ? shownFacts : shownFacts + [""])
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(0)
            }
            if let badge = primaryBadge {
                KinoRatingBadge(value: badge, size: size)
                    .foregroundStyle(badgeColor)
                    .fixedSize()
                    .layoutPriority(1)
            }
        }
    }

    /// Generates `(keptFactsCount, keptBadgesCount)` fallback permutations, fullest combinations first.
    public static func candidates(_ facts: Int, _ badges: Int, keepsFacts: Bool = false) -> [[Int]] {
        guard badges > 0 else { return facts > 0 ? [[facts, 0]] : [] }
        var list: [[Int]] = []
        for badgeCount in stride(from: badges, through: 1, by: -1) {
            let minFacts = min(facts, 1)
            for kept in stride(from: facts, through: minFacts, by: -1) {
                list.append([kept, badgeCount])
            }
        }
        if facts > 0, !keepsFacts {
            list.append([0, 1])
        }
        return list
    }

    private func factsText(_ parts: [String]) -> some View {
        Text(parts.joined(separator: " · ").trimmingCharacters(in: .whitespaces))
            .font(KinoTheme.Typography.monoMeta(size: size, weight: .medium))
            .foregroundStyle(factsColor)
    }
}
