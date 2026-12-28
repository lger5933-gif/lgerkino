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

    /// Blends the poster's dominant hue softly into warm obsidian so bright posters
    /// still yield rich, high-contrast legibility behind white editorial typography.
    private func cinemaTint(_ paint: KinoCoverPaint) -> Color {
        let baseR = 0.059 // ~#0F0E0D
        let baseG = 0.055
        let baseB = 0.051
        let tintWeight = 0.22
        return Color(
            .sRGB,
            red: min(0.22, baseR * (1 - tintWeight) + paint.red * tintWeight),
            green: min(0.20, baseG * (1 - tintWeight) + paint.green * tintWeight),
            blue: min(0.20, baseB * (1 - tintWeight) + paint.blue * tintWeight),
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
            let bottomBase: Color = theme == .daylight ? Color(hex: 0x0F0E0D) : Color(hex: 0x0F0E0D)
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.42), location: 0.0),
                    .init(color: Color.black.opacity(0.10), location: 0.16),
                    .init(color: Color.clear, location: 0.24),
                    .init(color: Color.clear, location: start),
                    .init(color: deepTint.opacity(0.56), location: min(0.76, start + 0.22)),
                    .init(color: deepTint.opacity(0.88), location: 0.90),
                    .init(color: bottomBase.opacity(theme == .daylight ? 0.95 : 1.0), location: 1.0)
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
                ? [Color(hex: 0x1A1816), Color(hex: 0x131110), Color(hex: 0x0F0E0D)]
                : (theme == .daylight
                    ? [Color(hex: 0xEAE4D7), Color(hex: 0xF1ECE1), Color(hex: 0xF5F1E8)]
                    : [Color(hex: 0x1A1816), Color(hex: 0x0F0E0D)]),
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
        pullOnly: Bool = false,
        onChange: @escaping (CGFloat) -> Void
    ) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: CGFloat.self) { geo in
                let raw = -(geo.contentOffset.y + geo.contentInsets.top)
                return ((pullOnly ? max(0, raw) : raw) * 2).rounded() / 2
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
    func kinoLegacyScrollOffsetProbe(coordinateSpace: String, pullOnly: Bool = false) -> some View {
        if #available(iOS 18.0, *) {
            self
        } else {
            self.background(
                GeometryReader { geo in
                    let offset = geo.frame(in: .named(coordinateSpace)).minY
                    Color.clear.preference(
                        key: KinoHeroScrollOffsetKey.self,
                        value: pullOnly ? max(0, offset) : offset
                    )
                }
            )
        }
    }
}

// MARK: - Editorial Quiet Luxury Shared Primitives (Paper & Obsidian)

/// Self-contained color tokens for the Editorial Framing Protocol so cinema modules stay
/// decoupled from shell token changes while honoring `#F5F1E8` / `#FBF9F4` (daylight) and
/// `#0F0E0D` / `#1A1816` (obsidian darkroom).
enum EditorialPalette {
    static let lightCanvasHex: UInt32 = 0xF5F1E8
    static let lightCardHex: UInt32 = 0xFBF9F4
    static let lightElevatedHex: UInt32 = 0xFFFDF8
    static let lightInkHex: UInt32 = 0x1F1C19
    static let lightMutedInkHex: UInt32 = 0x686058
    static let lightAccentHex: UInt32 = 0xB84A32

    static let darkCanvasHex: UInt32 = 0x0F0E0D
    static let darkCardHex: UInt32 = 0x1A1816
    static let darkElevatedHex: UInt32 = 0x23201D
    static let darkInkHex: UInt32 = 0xF4F0E8
    static let darkMutedInkHex: UInt32 = 0xA8A095
    static let darkAccentHex: UInt32 = 0xDC6B4E

    static func canvas(for theme: KinoGlassTheme) -> Color {
        theme == .daylight ? Color(hex: lightCanvasHex) : Color(hex: darkCanvasHex)
    }

    static func cardSurface(for theme: KinoGlassTheme) -> Color {
        switch theme {
        case .daylight: return Color(hex: lightCardHex)
        case .translucent: return Color.white.opacity(0.09)
        case .obsidian: return Color(hex: darkCardHex)
        }
    }

    static func elevatedSurface(for theme: KinoGlassTheme) -> Color {
        switch theme {
        case .daylight: return Color(hex: lightElevatedHex)
        case .translucent: return Color.white.opacity(0.14)
        case .obsidian: return Color(hex: darkElevatedHex)
        }
    }

    static func primaryInk(for theme: KinoGlassTheme) -> Color {
        theme == .daylight ? Color(hex: lightInkHex) : Color(hex: darkInkHex)
    }

    static func secondaryInk(for theme: KinoGlassTheme) -> Color {
        theme == .daylight ? Color(hex: lightMutedInkHex) : Color(hex: darkMutedInkHex)
    }

    static func tertiaryInk(for theme: KinoGlassTheme) -> Color {
        theme == .daylight ? Color(hex: 0x736B63) : Color(hex: 0x958B81)
    }

    static func accent(for theme: KinoGlassTheme, palette: KinoAccentPalette = .terracotta) -> Color {
        Color(hex: theme == .daylight ? palette.paperInkHex : palette.darkInkHex)
    }

    static var onMediaPrimary: Color { KinoTheme.Palette.onMediaPrimary }
    static var onMediaSecondary: Color { KinoTheme.Palette.onMediaSecondary }

    static func hairline(for theme: KinoGlassTheme) -> Color {
        theme == .daylight
            ? Color(hex: lightInkHex, opacity: 0.08)
            : Color(hex: 0xF5EFE6, opacity: 0.10)
    }

    static func innerStroke(for theme: KinoGlassTheme) -> Color {
        theme == .daylight
            ? Color.black.opacity(0.08)
            : Color.white.opacity(0.12)
    }

    static func contactShadow(for theme: KinoGlassTheme) -> Color {
        theme == .daylight
            ? Color(hex: 0x2B2118, opacity: 0.14)
            : Color.black.opacity(0.42)
    }

    static func ambientShadow(for theme: KinoGlassTheme) -> Color {
        theme == .daylight
            ? Color(hex: 0x2B2118, opacity: 0.07)
            : Color.black.opacity(0.28)
    }
}

/// Editorial serif + tabular mono font helpers compatible with iOS 16+.
enum EditorialTypography {
    #if canImport(UIKit)
    private static let songtiBoldName: String? = {
        for name in ["STSongti-SC-Bold", "SongtiSC-Bold", "STSongti-SC-Black"] {
            if UIFont(name: name, size: 24) != nil { return name }
        }
        return nil
    }()

    private static let songtiSemiBoldName: String? = {
        for name in ["STSongti-SC-Semibold", "SongtiSC-Semibold", "STSongti-SC-Bold", "STSongti-SC-Regular"] {
            if UIFont(name: name, size: 20) != nil { return name }
        }
        return nil
    }()
    #endif

    static func serifTitle(size: CGFloat, weight: Font.Weight = .bold) -> Font {
        #if canImport(UIKit)
        let candidate = (weight == .bold || weight == .heavy) ? songtiBoldName : songtiSemiBoldName
        if let name = candidate {
            return .custom(name, size: size)
        }
        #endif
        return .system(size: size, weight: weight, design: .serif)
    }

    static func monoMeta(size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced).monospacedDigit()
    }
}

/// Monochrome frosted mono rating micro-badge (e.g. `TMDB 6.6`, `豆瓣 8.4`) with zero fluorescent hues.
struct EditorialMonochromeRatingBadge: View {
    let value: DiscoverRatingValue
    var theme: KinoGlassTheme = .daylight
    var onPicture: Bool = true
    var fontSize: CGFloat = 10.5

    static func shortLabel(for site: DiscoverRatingValue.Site) -> String {
        switch site {
        case .douban: return "豆瓣"
        case .bangumi: return "BGM"
        case .imdb: return "IMDb"
        case .tmdb: return "TMDB"
        case .trakt: return "TRK"
        case .metacritic: return "MC"
        case .letterboxd: return "LB"
        case .tomatometer: return "RT"
        case .popcornmeter: return "AUD"
        }
    }

    var body: some View {
        let label = Self.shortLabel(for: value.site)
        HStack(spacing: 4) {
            Text(label)
                .font(EditorialTypography.monoMeta(size: max(9, fontSize - 1), weight: .semibold))
                .tracking(0.4)
                .opacity(0.76)
            Text(value.score)
                .font(EditorialTypography.monoMeta(size: fontSize, weight: .bold))
        }
        .foregroundStyle(onPicture ? Color(hex: 0xF4F0E8) : EditorialPalette.primaryInk(for: theme))
        .padding(.horizontal, onPicture ? 8.5 : 6)
        .padding(.vertical, onPicture ? 3.5 : 2)
        .background {
            if onPicture {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule(style: .continuous)
                            .fill(Color(hex: 0x141210, opacity: 0.58))
                    }
            } else {
                Capsule(style: .continuous)
                    .fill(EditorialPalette.cardSurface(for: theme))
            }
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    onPicture ? Color.white.opacity(0.22) : EditorialPalette.hairline(for: theme),
                    lineWidth: 0.5
                )
        }
        .fixedSize()
        .accessibilityLabel("\(label) \(value.score)")
    }
}

/// Deterministic cached monochrome paper-grain tile rendered once via LCG PRNG.
#if canImport(UIKit)
enum EditorialGrainTileCache {
    static let tileImage: UIImage = {
        let size = 128
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        var state: UInt64 = 0x5EED_CAFE_BABA_1337
        for i in 0..<(size * size) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let sample = Int((state >> 33) & 0xFF)
            // Warm neutral grain centered around mid-tone for soft overlay texture.
            let v = UInt8(max(0, min(255, sample)))
            let offset = i * 4
            pixels[offset] = v
            pixels[offset + 1] = UInt8(max(0, Int(v) - 3))
            pixels[offset + 2] = UInt8(max(0, Int(v) - 8))
            pixels[offset + 3] = 28 // ~11% alpha inside tile; further scaled at view layer
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cg = CGImage(
                  width: size,
                  height: size,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: size * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            return UIImage()
        }
        return UIImage(cgImage: cg, scale: 2.0, orientation: .up)
    }()
}
#endif

/// Warm grain-textured editorial placeholder card used when artwork is absent or loading.
struct EditorialGrainPlaceholder: View {
    var theme: KinoGlassTheme = .daylight
    var icon: String = "film"
    var caption: String? = nil
    var cornerRadius: CGFloat = 12
    var showBorder: Bool = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            LinearGradient(
                colors: theme == .daylight
                    ? [Color(hex: 0xEDE7DA), Color(hex: 0xE3DBCA)]
                    : [Color(hex: 0x221F1C), Color(hex: 0x161412)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            #if canImport(UIKit)
            Image(uiImage: EditorialGrainTileCache.tileImage)
                .resizable(resizingMode: .tile)
                .opacity(theme == .daylight ? 0.36 : 0.28)
                .allowsHitTesting(false)
            #endif

            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(EditorialPalette.secondaryInk(for: theme).opacity(0.75))
                if let caption, !caption.isEmpty {
                    Text(caption)
                        .font(EditorialTypography.monoMeta(size: 9.5, weight: .medium))
                        .foregroundStyle(EditorialPalette.secondaryInk(for: theme).opacity(0.70))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                }
            }
        }
        .clipShape(shape)
        .overlay {
            if showBorder {
                shape.strokeBorder(EditorialPalette.innerStroke(for: theme), lineWidth: 0.5)
            }
        }
    }
}

/// Isolated observable tracker for pull-to-refresh film-reel overscroll so 120Hz scrolling
/// never invalidates parent ScrollView bodies. Fires `KinoHaptics.shared.lockEngage()` once
/// upon passing threshold.
@MainActor
final class EditorialPullRefreshTracker: ObservableObject {
    @Published private(set) var progress: CGFloat = 0
    @Published private(set) var isRefreshing: Bool = false

    private let threshold: CGFloat
    private var didTriggerHaptic: Bool = false

    init(threshold: CGFloat = 68) {
        self.threshold = max(36, threshold)
    }

    func update(pullOffset: CGFloat) {
        let clamped = max(0, pullOffset)
        let next = min(1.15, clamped / threshold)

        if next >= 1.0 && !didTriggerHaptic && !isRefreshing {
            didTriggerHaptic = true
            KinoHaptics.shared.lockEngage()
        } else if next < 0.25 && !isRefreshing {
            didTriggerHaptic = false
        }

        if abs(next - progress) > 0.015 {
            progress = next
        }
    }

    func beginRefreshing() {
        if !isRefreshing {
            isRefreshing = true
            progress = 1.0
        }
    }

    func endRefreshing() {
        if isRefreshing {
            isRefreshing = false
            didTriggerHaptic = false
            withAnimation(.easeOut(duration: 0.24)) {
                progress = 0
            }
        }
    }
}

/// Subtle film-counter / reel-arc pull-to-refresh indicator rendered cleanly above scroll content.
struct EditorialFilmReelPullIndicator: View {
    @ObservedObject var tracker: EditorialPullRefreshTracker
    let theme: KinoGlassTheme

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinAngle: Double = 0

    private var pullProgress: CGFloat {
        tracker.progress
    }

    private var isActive: Bool {
        tracker.isRefreshing || pullProgress > 0.08
    }

    private var displayProgress: CGFloat {
        tracker.isRefreshing ? 1.0 : min(1.0, pullProgress)
    }

    private var isReady: Bool {
        tracker.isRefreshing || pullProgress >= 1.0
    }

    private var statusText: String {
        if tracker.isRefreshing {
            return "正在刷新…"
        }
        if pullProgress >= 1.0 {
            return "松开刷新"
        }
        return "下拉刷新 · \(Int(displayProgress * 100))%"
    }

    private var resolvedOpacity: Double {
        if tracker.isRefreshing { return 1.0 }
        let normalized = Double((pullProgress - 0.08) / 0.35)
        return max(0.0, min(1.0, normalized))
    }

    private var resolvedScale: CGFloat {
        if tracker.isRefreshing { return 1.0 }
        return 0.90 + 0.10 * min(1.0, pullProgress)
    }

    var body: some View {
        Group {
            if isActive {
                indicatorPill
                    .opacity(resolvedOpacity)
                    .scaleEffect(reduceMotion ? 1 : resolvedScale)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92)))
                    .onAppear(perform: syncSpin)
                    .onChange(of: reduceMotion) { _ in syncSpin() }
                    .onDisappear { spinAngle = 0 }
                    .onChange(of: tracker.isRefreshing) { _ in
                        syncSpin()
                    }
            }
        }
        .animation(.easeOut(duration: 0.18), value: isActive)
        .allowsHitTesting(false)
        .accessibilityHidden(!isActive)
    }

    private var indicatorPill: some View {
        let accent: Color = EditorialPalette.accent(for: theme)
        let ink: Color = EditorialPalette.secondaryInk(for: theme)
        let labelColor: Color = isReady ? EditorialPalette.primaryInk(for: theme) : ink
        let surface: Color = EditorialPalette.cardSurface(for: theme).opacity(0.95)
        let hairline: Color = EditorialPalette.hairline(for: theme)
        let shadowColor: Color = EditorialPalette.ambientShadow(for: theme)
        let capsule = Capsule(style: .continuous)

        return HStack(spacing: 8) {
            reelIcon(accent: accent, ink: ink, hairline: hairline)

            Text(statusText)
                .font(EditorialTypography.monoMeta(size: 10.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(labelColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(surface, in: capsule)
        .overlay(capsule.strokeBorder(hairline, lineWidth: 0.5))
        .shadow(color: shadowColor, radius: 8, x: 0, y: 3)
    }

    private func reelIcon(accent: Color, ink: Color, hairline: Color) -> some View {
        let trimEnd: CGFloat = tracker.isRefreshing ? 0.62 : displayProgress
        let rotationDeg: Double = tracker.isRefreshing ? spinAngle : -90.0
        let dotColor: Color = isReady ? accent : ink.opacity(0.55)

        return ZStack {
            Circle()
                .stroke(hairline, lineWidth: 1.5)

            Circle()
                .trim(from: 0, to: trimEnd)
                .stroke(accent, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .rotationEffect(.degrees(rotationDeg))

            Circle()
                .fill(dotColor)
                .frame(width: 3.5, height: 3.5)
        }
        .frame(width: 18, height: 18)
    }

    private func syncSpin() {
        if tracker.isRefreshing && !reduceMotion {
            spinAngle = 0
            withAnimation(.linear(duration: 0.95).repeatForever(autoreverses: false)) {
                spinAngle = 360
            }
        } else {
            spinAngle = 0
        }
    }
}
