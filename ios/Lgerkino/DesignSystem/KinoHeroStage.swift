import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Pinned, Prefetched Full-Bleed Hero Stage (Discover / Watch Now)
//
// Architecture note:
// Parent ScrollView pages MUST hold `KinoHeroScrollBox` inside `@State` (NOT `@StateObject`).
// Holding `@StateObject` on the parent view subscribes the parent's `body` to every scroll tick,
// re-diffing the entire LazyVStack at 120Hz. `KinoHeroScrollBox` keeps the `KinoHeroScrollModel`
// reference stable across view updates while ONLY `KinoHeroBackdropStage` observes it via `@ObservedObject`.

/// Discrete boolean threshold observable so floating top bars only re-render ONCE when crossing
/// the hero boundary instead of subscribing to 120Hz scroll-offset ticks.
@MainActor
public final class KinoHeroHeaderThreshold: ObservableObject {
    @Published public private(set) var isScrolledPastHero: Bool = false

    public init() {}

    public func update(isPast: Bool) {
        if isScrolledPastHero != isPast {
            isScrolledPastHero = isPast
        }
    }
}

@MainActor
public final class KinoHeroScrollBox {
    public let model: KinoHeroScrollModel
    public let headerThreshold: KinoHeroHeaderThreshold

    public init() {
        let threshold = KinoHeroHeaderThreshold()
        self.headerThreshold = threshold
        self.model = KinoHeroScrollModel(headerThreshold: threshold)
    }
}

/// Isolated scroll offset model observed ONLY by hero backdrop views so fast scrolling never
/// invalidates or re-evaluates the parent page's LazyVStack, shelves, or sorted data properties.
@MainActor
public final class KinoHeroScrollModel: ObservableObject {
    @Published public private(set) var delta: CGFloat = 0
    @Published public private(set) var clampedOffset: CGFloat = 0

    private weak var headerThreshold: KinoHeroHeaderThreshold?

    /// Captured once on initial rest layout (non-@Published so it NEVER triggers parent relayout).
    private var capturedRestOffset: CGFloat?

    public init(headerThreshold: KinoHeroHeaderThreshold? = nil) {
        self.headerThreshold = headerThreshold
    }

    /// Updates scroll delta without touching parent `@State` or feeding back into hero frame height.
    public func updateFromScroll(rawOffset: CGFloat, stageHeight: CGFloat) {
        if capturedRestOffset == nil {
            // Only lock a plausible top resting offset (between 0 and 140pt for safe-area/nav inset).
            capturedRestOffset = min(max(rawOffset, 0), 140)
        }
        let restOffset = capturedRestOffset ?? 0
        update(rawOffset: rawOffset, restOffset: restOffset, stageHeight: stageHeight)
    }

    public func update(rawOffset: CGFloat, restOffset: CGFloat, stageHeight: CGFloat) {
        let floor = restOffset - stageHeight - 120
        let clamped = max(rawOffset, floor)
        let nextDelta = clamped - restOffset
        if abs(nextDelta - delta) > 0.75 {
            delta = nextDelta
        }
        headerThreshold?.update(isPast: nextDelta < -(stageHeight - 104))
    }

    public func updateDetailOffset(_ rawOffset: CGFloat, heroHeight: CGFloat) {
        // Clamp both top stretch and bottom off-screen floor so scrolling below the hero produces zero updates.
        let clamped = min(max(rawOffset, -(heroHeight + 120)), heroHeight)
        if abs(clamped - clampedOffset) > 0.75 {
            clampedOffset = clamped
        }
        headerThreshold?.update(isPast: rawOffset < -(heroHeight * 0.50))
    }

    public func resetAnchor() {
        capturedRestOffset = nil
    }
}

public enum KinoHeroScrimStyle: Sendable {
    /// Rich theatrical dark lower vignette so white editorial display typography pops over
    /// full-bleed posters in every theme (Obsidian, Translucent, and Daylight).
    case cinematicPoster
    /// Legacy theme-adaptive mist scrim.
    case adaptive
}

struct KinoHeroBackdropStage: View {
    @Environment(\.kinoGlassTheme) private var rawTheme
    @Environment(\.colorScheme) private var stageScheme
    @Environment(\.kinoIsTabActive) private var isTabActive
    @ObservedObject var scrollModel: KinoHeroScrollModel

    let urls: [String]
    let index: Int
    let height: CGFloat
    /// Fraction of the height where the cinematic bottom scrim starts deepening behind typography.
    var mistStart: Double = 0.44
    var scrimStyle: KinoHeroScrimStyle = .cinematicPoster
    var onPaintResolved: ((KinoCoverPaint?) -> Void)?

    @State private var paints: [String: KinoCoverPaint] = [:]
    @State private var didRevealFirstArtwork: Bool = false

    private var theme: KinoGlassTheme { rawTheme.resolved(for: stageScheme) }

    private var currentURL: String {
        guard !urls.isEmpty else { return "" }
        return urls[min(max(0, index), urls.count - 1)]
    }

    /// Current slide first, then immediate neighbours (wrapping), at most 3 artworks kept in memory
    /// so cold launch never saturates CPU with 5 concurrent cover-paint jobs.
    private var windowURLs: [String] {
        guard !urls.isEmpty else { return [] }
        let i = min(max(0, index), urls.count - 1)
        var out: [String] = []
        for step in [0, 1, -1] {
            let j = ((i + step) % urls.count + urls.count) % urls.count
            let u = urls[j]
            if !u.isEmpty && !out.contains(u) { out.append(u) }
        }
        return out
    }

    var body: some View {
        let scrollDelta = scrollModel.delta
        let stretch = max(0, scrollDelta)
        let pullScale = height > 0 ? (1.0 + stretch / height) : 1.0
        let lift = min(0, scrollDelta) * 0.52
        let hidden = scrollDelta < -(height + 80)

        ZStack(alignment: .top) {
            if let paint = paints[currentURL] {
                artwork(paint)
                    .id(currentURL)
                    .scaleEffect(didRevealFirstArtwork ? 1.0 : 1.03)
                    .transition(.opacity)
                    .onAppear {
                        if !didRevealFirstArtwork {
                            withAnimation(.easeOut(duration: 0.28)) {
                                didRevealFirstArtwork = true
                            }
                        }
                    }
            } else {
                placeholder
            }
        }
        .animation(.easeInOut(duration: 0.26), value: currentURL)
        .animation(.easeOut(duration: 0.24), value: paints[currentURL] != nil)
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(height: height, alignment: .top)
        // GPU-only pull-down scale & parallax lift (zero frame relayout, zero texture teardown on scroll).
        .scaleEffect(pullScale, anchor: .top)
        .offset(y: lift)
        .opacity(hidden ? 0 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: windowURLs.joined(separator: "|")) {
            await prefetchWindow()
        }
        .onChange(of: currentURL) { url in
            if let hit = paints[url] {
                onPaintResolved?(hit)
            }
        }
    }

    private func artwork(_ paint: KinoCoverPaint) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                Image(decorative: paint.image, scale: 1.0, orientation: .up)
                    .resizable()
                    .scaledToFill()
            }
            .overlay { scrim(paint) }
            .clipped()
    }

    /// Blends the poster's dominant hue softly into deep cinema charcoal so bright posters
    /// still yield rich, high-contrast legibility behind white editorial typography.
    private func cinemaTint(_ paint: KinoCoverPaint) -> Color {
        let baseR = 0.075 // ~#131210
        let baseG = 0.071
        let baseB = 0.063
        let tintWeight = 0.24
        return Color(
            .sRGB,
            red: min(0.24, baseR * (1 - tintWeight) + paint.red * tintWeight),
            green: min(0.22, baseG * (1 - tintWeight) + paint.green * tintWeight),
            blue: min(0.22, baseB * (1 - tintWeight) + paint.blue * tintWeight),
            opacity: 1.0
        )
    }

    /// High-contrast cinematic gradient scrim:
    /// - Top dark vignette ensures status bar & floating glass controls remain crisp on any bright poster.
    /// - Center band remains 100% untouched theatrical artwork.
    /// - Lower cinema veil guarantees luminous white hero titles, ratings & actions stay effortlessly legible.
    @ViewBuilder
    private func scrim(_ paint: KinoCoverPaint) -> some View {
        let start = max(0.32, min(0.68, mistStart))
        switch scrimStyle {
        case .cinematicPoster:
            let deepTint = cinemaTint(paint)
            let bottomBase: Color = theme == .daylight ? Color(hex: 0x13110F) : Color(hex: 0x131210)
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.46), location: 0.0),
                    .init(color: Color.black.opacity(0.12), location: 0.16),
                    .init(color: Color.clear, location: 0.24),
                    .init(color: Color.clear, location: start),
                    .init(color: deepTint.opacity(0.56), location: min(0.76, start + 0.22)),
                    .init(color: deepTint.opacity(0.88), location: 0.90),
                    .init(color: bottomBase.opacity(theme == .daylight ? 0.96 : 1.0), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .adaptive:
            if theme == .daylight {
                LinearGradient(
                    stops: [
                        .init(color: Color(hex: 0xF5F1E8).opacity(0.25), location: 0.0),
                        .init(color: Color.clear, location: 0.18),
                        .init(color: Color.clear, location: start),
                        .init(color: paint.mistColor.opacity(0.72), location: min(0.84, start + 0.24)),
                        .init(color: Color(hex: 0xF5F1E8).opacity(0.95), location: 0.94),
                        .init(color: Color(hex: 0xF5F1E8), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.42), location: 0.0),
                        .init(color: Color.black.opacity(0.10), location: 0.16),
                        .init(color: Color.clear, location: start),
                        .init(color: paint.color.opacity(0.72), location: min(0.86, start + 0.26)),
                        .init(color: paint.color, location: 0.97)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }

    private var placeholder: some View {
        LinearGradient(
            colors: scrimStyle == .cinematicPoster
                ? [Color(hex: 0x221E1A), Color(hex: 0x171512), Color(hex: 0x131210)]
                : (theme == .daylight
                    ? [Color(hex: 0xEAE4D7), Color(hex: 0xF1ECE1), Color(hex: 0xF5F1E8)]
                    : [Color(hex: 0x201D19), Color(hex: 0x131210)]),
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .overlay {
            if !currentURL.isEmpty && isTabActive {
                KinoIrisLoader(size: 28)
            }
        }
    }

    @MainActor
    private func prefetchWindow() async {
        let window = windowURLs
        guard let first = window.first else { return }
        // Drop artworks that left the window (bounded memory: ~5 decoded posters).
        paints = paints.filter { window.contains($0.key) }

        if paints[first] == nil, let p = await KinoCoverPainter.shared.paint(for: first) {
            guard !Task.isCancelled else { return }
            paints[first] = p
        }
        if first == currentURL {
            onPaintResolved?(paints[first])
        }

        // Stagger neighbor prefetches gently so cold launch never saturates CPU with concurrent blur jobs.
        let rest = window.dropFirst().filter { paints[$0] == nil }
        guard !rest.isEmpty else { return }
        try? await Task.sleep(nanoseconds: 550_000_000)
        for url in rest {
            guard !Task.isCancelled else { return }
            if let paint = await KinoCoverPainter.shared.paint(for: url) {
                guard !Task.isCancelled else { return }
                paints[url] = paint
                if url == currentURL {
                    onPaintResolved?(paint)
                }
            }
        }
    }
}

// MARK: - Artwork URL helpers

enum KinoHeroArtwork {
    /// Upgrades thumbnail-sized poster URLs (TMDB / Douban / Bangumi) to a size that stays sharp full-width.
    static func highResPoster(_ raw: String) -> String {
        var url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = url.range(of: #"/t/p/w\d+/"#, options: .regularExpression) {
            url.replaceSubrange(range, with: "/t/p/w780/")
        }
        for small in ["/s_ratio_poster/", "/m_ratio_poster/", "/m/public/", "/s/public/"] {
            let large = small.contains("ratio") ? "/l_ratio_poster/" : "/l/public/"
            url = url.replacingOccurrences(of: small, with: large)
        }
        for small in ["/pic/cover/c/", "/pic/cover/m/", "/pic/cover/s/", "/pic/cover/g/"] {
            url = url.replacingOccurrences(of: small, with: "/pic/cover/l/")
        }
        return url
    }
}

// MARK: - iOS 16+ Top-Rounded Architectural Sheet Shape

/// Cleanly rounds only the top corners so the warm-paper shelf deck can rise cleanly
/// out of a full-bleed dark theatrical poster stage without needing iOS 17+ UnevenRoundedRectangle.
public struct KinoTopRoundedShape: Shape {
    public var radius: CGFloat

    public init(radius: CGFloat = 26) {
        self.radius = radius
    }

    public func path(in rect: CGRect) -> Path {
        #if canImport(UIKit)
        let bezier = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: [.topLeft, .topRight],
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(bezier.cgPath)
        #else
        return Path(roundedRect: rect, cornerRadius: radius)
        #endif
    }
}

/// Reusable preference key for zero-parent-rerender hero scroll tracking on iOS 16-17.
struct KinoHeroScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Bridges native `onScrollGeometryChange` on iOS 18+ (zero GeometryReader / PreferenceKey overhead)
/// while preserving `PreferenceKey` compatibility on iOS 16-17.
extension View {
    @ViewBuilder
    func kinoTrackScrollOffset(
        coordinateSpace: String,
        onChange: @escaping (CGFloat) -> Void
    ) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: CGFloat.self) { geo in
                let raw = -(geo.contentOffset.y + geo.contentInsets.top)
                return (raw * 2).rounded() / 2
            } action: { _, newMinY in
                onChange(newMinY)
            }
        } else {
            self
                .coordinateSpace(name: coordinateSpace)
                .onPreferenceChange(KinoHeroScrollOffsetKey.self, perform: onChange)
        }
    }

    /// Attaches the iOS 16-17 `GeometryReader` probe ONLY when `onScrollGeometryChange` is unavailable.
    @ViewBuilder
    func kinoLegacyScrollOffsetProbe(coordinateSpace: String) -> some View {
        if #available(iOS 18.0, *) {
            self
        } else {
            self.background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: KinoHeroScrollOffsetKey.self,
                        value: geo.frame(in: .named(coordinateSpace)).minY
                    )
                }
            )
        }
    }
}
