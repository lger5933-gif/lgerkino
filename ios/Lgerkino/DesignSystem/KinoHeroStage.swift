import SwiftUI

// MARK: - Pinned, Prefetched Full-Bleed Hero Stage (Discover / Watch Now)
//
// Why this exists:
// 1. The old hero painted ONE backdrop inside the ScrollView and only started downloading + colour-analysing
//    the next artwork after the page index changed, so the title flipped instantly while the picture lagged
//    "two beats" behind. Here every slide in a ±2 window is resolved ahead of time and swapped in the same
//    frame as the title with a short cross-fade.
// 2. Inside a ScrollView, content still respects the top safe area, which left a blank band above the artwork.
//    The stage is mounted OUTSIDE the ScrollView, pinned to the screen top, and driven by the scroll delta
//    (parallax up, elastic stretch on pull-down), so the artwork always reaches the very top edge.

/// Isolated scroll offset model observed ONLY by hero backdrop views so fast scrolling never
/// invalidates or re-evaluates the parent page's LazyVStack, shelves, or sorted data properties.
@MainActor
final class KinoHeroScrollModel: ObservableObject {
    @Published private(set) var delta: CGFloat = 0
    @Published private(set) var clampedOffset: CGFloat = 0

    func update(rawOffset: CGFloat, restOffset: CGFloat, stageHeight: CGFloat) {
        let floor = restOffset - stageHeight - 120
        let clamped = max(rawOffset, floor)
        let nextDelta = clamped - restOffset
        if abs(nextDelta - delta) > 0.75 {
            delta = nextDelta
        }
    }

    func updateDetailOffset(_ rawOffset: CGFloat, heroHeight: CGFloat) {
        // Clamp both top stretch and bottom off-screen floor so scrolling below the hero produces zero updates.
        let clamped = min(max(rawOffset, -(heroHeight + 120)), heroHeight)
        if abs(clamped - clampedOffset) > 0.75 {
            clampedOffset = clamped
        }
    }
}

struct KinoHeroBackdropStage: View {
    @Environment(\.kinoGlassTheme) private var rawTheme
    @Environment(\.colorScheme) private var stageScheme
    @ObservedObject var scrollModel: KinoHeroScrollModel

    let urls: [String]
    let index: Int
    let height: CGFloat
    /// Fraction of the height where the artwork starts dissolving into the page colour.
    var mistStart: Double = 0.5
    var onPaintResolved: ((KinoCoverPaint?) -> Void)?

    @State private var paints: [String: KinoCoverPaint] = [:]

    private var theme: KinoGlassTheme { rawTheme.resolved(for: stageScheme) }

    private var currentURL: String {
        guard !urls.isEmpty else { return "" }
        return urls[min(max(0, index), urls.count - 1)]
    }

    /// Current slide first, then its neighbours (wrapping), at most 5 artworks kept in memory.
    private var windowURLs: [String] {
        guard !urls.isEmpty else { return [] }
        let i = min(max(0, index), urls.count - 1)
        var out: [String] = []
        for step in [0, 1, -1, 2, -2] {
            let j = ((i + step) % urls.count + urls.count) % urls.count
            let u = urls[j]
            if !u.isEmpty && !out.contains(u) { out.append(u) }
        }
        return out
    }

    var body: some View {
        let scrollDelta = scrollModel.delta
        let stretch = max(0, scrollDelta)
        let lift = min(0, scrollDelta) * 0.6
        let hidden = scrollDelta < -(height + 80)

        ZStack(alignment: .top) {
            if !hidden {
                if let paint = paints[currentURL] {
                    artwork(paint, stretch: stretch)
                        .id(currentURL)
                        .transition(.opacity)
                } else {
                    placeholder(stretch: stretch)
                }
            }
        }
        .animation(.easeInOut(duration: 0.30), value: currentURL)
        .animation(.easeOut(duration: 0.24), value: paints[currentURL] != nil)
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(height: height + stretch, alignment: .top)
        .offset(y: lift)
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

    private func artwork(_ paint: KinoCoverPaint, stretch: CGFloat) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height + stretch)
            .overlay {
                Image(decorative: paint.image, scale: 1.0, orientation: .up)
                    .resizable()
                    .scaledToFill()
            }
            .overlay { scrim(paint) }
            .clipped()
    }

    @ViewBuilder
    private func scrim(_ paint: KinoCoverPaint) -> some View {
        let start = max(0.2, min(0.8, mistStart))
        if theme == .daylight {
            LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.26), location: 0),
                    .init(color: Color.clear, location: 0.12),
                    .init(color: Color.clear, location: start),
                    .init(color: paint.mistColor.opacity(0.82), location: min(0.97, start + 0.22)),
                    .init(color: paint.mistColor, location: 0.97)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.30), location: 0),
                    .init(color: Color.clear, location: 0.14),
                    .init(color: Color.clear, location: start),
                    .init(color: paint.color.opacity(0.80), location: min(0.97, start + 0.24)),
                    .init(color: paint.color, location: 0.97)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private func placeholder(stretch: CGFloat) -> some View {
        LinearGradient(
            colors: theme == .daylight
                ? [Color(hex: 0xEDEBE7), Color(hex: 0xF4F2EF)]
                : [Color(hex: 0x161D2E), Color(hex: 0x090C14)],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(maxWidth: .infinity)
        .frame(height: height + stretch)
        .overlay {
            if !currentURL.isEmpty {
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

        let rest = window.dropFirst().filter { paints[$0] == nil }
        guard !rest.isEmpty else { return }
        await withTaskGroup(of: (String, KinoCoverPaint?).self) { group in
            for url in rest {
                group.addTask { (url, await KinoCoverPainter.shared.paint(for: url)) }
            }
            for await (url, paint) in group {
                guard !Task.isCancelled else { return }
                if let paint {
                    paints[url] = paint
                    if url == currentURL { onPaintResolved?(paint) }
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
